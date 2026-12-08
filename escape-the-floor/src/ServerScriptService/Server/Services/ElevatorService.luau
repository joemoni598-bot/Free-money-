--!strict
-- ElevatorService: the shared lobby elevator.
--
-- States:
--   Idle       doors open, nobody inside
--   Countdown  at least one rider inside; departs at DepartAt (shortened when FastThreshold riders board)
--   Closing    doors sliding shut; whoever is inside when they finish is the party
--   Riding     the party is on its way (RunManager takes over)
--   Returning  a short pause, then the doors reopen for the next group
--
-- The server checks who is inside the cab 5 times a second, from its own view of character positions.
-- At most Capacity riders: anyone who steps in after it's full is moved back outside.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local DataService = require(script.Parent.DataService)
local RemoteGuard = require(script.Parent.RemoteGuard)
local RunManager = require(script.Parent.RunManager)
local ElevatorCab = require(script.Parent.Parent.Lib.ElevatorCab)

local ElevatorService = {}

local E = Config.Elevator
local C = Config.Colors

type State = "Idle" | "Countdown" | "Closing" | "Riding" | "Returning"

local cab: ElevatorCab.Cab
local state: State = "Idle"
local departAt = 0
local boardedAt: { [Player]: number } = {} -- when each current occupant stepped in (first come, first served)
local lastBroadcast = ""

local function rootOf(player: Player): BasePart?
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not char or not hum or hum.Health <= 0 then
		return nil
	end
	return char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- Players physically inside the cab who are allowed to ride, oldest boarder first.
local function occupants(): { Player }
	local list = {}
	local now = os.clock()
	for _, player in Players:GetPlayers() do
		local root = rootOf(player)
		local inside = root ~= nil
			and cab:IsInside(root.Position)
			and not RunManager.IsInRun(player)
			and DataService.Get(player) ~= nil
		if inside then
			boardedAt[player] = boardedAt[player] or now
			table.insert(list, player)
		else
			boardedAt[player] = nil
		end
	end
	table.sort(list, function(a, b)
		return boardedAt[a] < boardedAt[b]
	end)
	return list
end

-- Moves anyone over capacity back out through the doors.
local function enforceCapacity(list: { Player }): { Player }
	if #list <= E.Capacity then
		return list
	end
	local kept = {}
	for i, player in list do
		if i <= E.Capacity then
			table.insert(kept, player)
		else
			boardedAt[player] = nil
			local char = player.Character
			if char then
				char:PivotTo(cab:OutsideSpot())
			end
			RemoteGuard.Notify(player, "The elevator is full! Catch the next one.", "error")
		end
	end
	return kept
end

local function broadcast(riders: { Player })
	local ids = {}
	for _, p in riders do
		table.insert(ids, p.UserId)
	end
	local payload = {
		State = state,
		Riders = ids,
		Capacity = E.Capacity,
		DepartAt = departAt,
	}
	-- Only send when something visible changed.
	local key = state .. "|" .. table.concat(ids, ",") .. "|" .. math.floor(departAt)
	if key ~= lastBroadcast then
		lastBroadcast = key
		RemoteGuard.FireAll("ElevatorState", payload)
	end
end

local function setState(s: State)
	state = s
end

local function depart()
	setState("Closing")
	cab:SetDial("DOORS CLOSING", C.Brass)
	broadcast(occupants())
	cab:SetDoors(false) -- yields until shut

	local party = enforceCapacity(occupants())
	if #party == 0 then
		cab:SetDoors(true)
		setState("Idle")
		return
	end

	setState("Riding")
	cab:SetDial("▼ ▼ ▼", Color3.fromRGB(255, 80, 60))
	cab:SetInfo("")
	broadcast(party)
	task.spawn(RunManager.StartRun, party, cab)
	task.wait(E.RideTime + 0.5)

	-- The riders have been moved to their floor; this cab "comes back" empty.
	setState("Returning")
	cab:SetDial("RETURNING…", C.Muted)
	broadcast({})
	task.wait(E.ReturnTime)
	cab:SetDial("▼ FLOOR ?")
	cab:SetDoors(true)
	setState("Idle")
end

local function step()
	if state ~= "Idle" and state ~= "Countdown" then
		return
	end
	local riders = enforceCapacity(occupants())
	local now = workspace:GetServerTimeNow()

	if state == "Idle" then
		if #riders > 0 then
			setState("Countdown")
			departAt = now + E.Countdown
		end
	elseif state == "Countdown" then
		if #riders == 0 then
			setState("Idle")
		elseif #riders >= E.FastThreshold then
			departAt = math.min(departAt, now + E.FastCountdown)
		end
	end

	if state == "Countdown" then
		local left = math.max(0, math.ceil(departAt - now))
		cab:SetDial(("DEPARTS IN %d"):format(left), C.Brass)
		cab:SetInfo(("%d / %d RIDERS"):format(#riders, E.Capacity))
		broadcast(riders)
		if now >= departAt then
			task.spawn(depart)
		end
	else
		cab:SetDial("▼ FLOOR ?")
		cab:SetInfo(("0 / %d RIDERS"):format(E.Capacity))
		broadcast(riders)
	end
end

function ElevatorService.GetCab(): ElevatorCab.Cab
	return cab
end

function ElevatorService.Init()
	-- Brass plinth in the middle of the plaza, then the cab on top with its doors facing the spawn (+Z).
	local plinthSize = Config.Lobby.ElevatorPlinthSize
	local plinth = Instance.new("Part")
	plinth.Name = "ElevatorPlinth"
	plinth.Anchored = true
	plinth.Size = plinthSize
	plinth.CFrame = CFrame.new(0, plinthSize.Y / 2, 0)
	plinth.Color = C.Brass
	plinth.Material = Enum.Material.Metal
	plinth.Parent = workspace

	local top = plinthSize.Y
	local origin = CFrame.lookAt(Vector3.new(0, top, 0), Vector3.new(0, top, 1))
	cab = ElevatorCab.new(origin, "LobbyElevator", workspace)
	cab:SetDoors(true, true)
	cab:SetInfo(("0 / %d RIDERS"):format(E.Capacity))

	Players.PlayerRemoving:Connect(function(player)
		boardedAt[player] = nil
	end)

	task.spawn(function()
		while true do
			task.wait(0.2)
			local ok, err = pcall(step)
			if not ok then
				warn("[ElevatorService] " .. tostring(err))
			end
		end
	end)
end

return ElevatorService
