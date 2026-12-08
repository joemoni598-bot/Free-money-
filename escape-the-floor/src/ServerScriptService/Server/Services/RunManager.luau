--!strict
-- RunManager: one "run" = one elevator party's trip to a floor.
--
--   StartRun(party, lobbyCab)
--     1. reserve a floor slot high above the lobby, build the floor, and its arrival cab and Exit Lift
--     2. tell riders the ride started (client: shake, flicker) and pre-stream the floor
--     3. after the ride, move every rider to the same spot in the arrival cab and open the doors
--     4. every 0.25 s: entered the Exit Lift → ESCAPED; died, fell or went home → FAILED; left → removed
--     5. when nobody is still active, or the collapse timer ends: pay rewards, send players back, clean up
--
-- The server decides everything. Escape is judged by the server's own view of each player's position.
-- Phase 3 adds Go Deeper / Go Home, floor selection by depth, and floor hazards.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local BaseService = require(script.Parent.BaseService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local RemoteGuard = require(script.Parent.RemoteGuard)
local ElevatorCab = require(script.Parent.Parent.Lib.ElevatorCab)

local FloorsFolder = script.Parent.Parent.Floors

local RunManager = {}

local R = Config.Run
local E = Config.Elevator

type MemberState = "Riding" | "Active" | "Escaped" | "Failed"

type Run = {
	Id: number,
	Slot: number,
	Depth: number,
	Floor: any, -- floor module
	Built: { [string]: any }?,
	ArrivalCab: ElevatorCab.Cab?,
	ExitCab: ElevatorCab.Cab?,
	Members: { [Player]: MemberState },
	EscapeOrder: number,
	EndsAt: number,
	FloorY: number,
	Ended: boolean,
	Conns: { RBXScriptConnection },
}

local slots: { [number]: Run? } = {}
local runOf: { [Player]: Run } = {}
local nextRunId = 0
local lobbyCabRef: ElevatorCab.Cab? = nil

local function send(run: Run, kind: string, data: { [string]: any }?)
	for player in run.Members do
		RemoteGuard.FireClient("RunEvent", player, kind, data or {})
	end
end

local function rootOf(player: Player): BasePart?
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not char or not hum or hum.Health <= 0 then
		return nil
	end
	return char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

function RunManager.IsInRun(player: Player): boolean
	return runOf[player] ~= nil
end

-- Picks the floor for a depth. Phase 2 has one placeholder floor; Phase 3 adds a weighted catalog.
local function pickFloor(_depth: number): any
	return require(FloorsFolder:WaitForChild("WaitingRoom") :: ModuleScript)
end

local function freeSlot(): number?
	for i = 1, R.MaxSlots do
		if not slots[i] then
			return i
		end
	end
	return nil
end

local function releaseMember(run: Run, player: Player)
	run.Members[player] = nil
	if runOf[player] == run then
		runOf[player] = nil
	end
end

-- Lobby landing spot for escaped players: just outside the lobby elevator's doors.
local function lobbyLanding(index: number): CFrame
	local cab = lobbyCabRef
	if cab then
		return cab:OutsideSpot() * CFrame.new((index % 4 - 1.5) * 3, 0, -(index // 4) * 3)
	end
	return CFrame.new(0, 5, 30)
end

local function fail(run: Run, player: Player, reason: string, sendHome: boolean)
	if run.Members[player] ~= "Active" and run.Members[player] ~= "Riding" then
		return
	end
	run.Members[player] = "Failed"
	RemoteGuard.FireClient("RunEvent", player, "result", { Escaped = false, Reason = reason, Depth = run.Depth })
	releaseMember(run, player)
	if sendHome then
		BaseService.SendHome(player)
	end
end

local function escape(run: Run, player: Player)
	if run.Members[player] ~= "Active" then
		return
	end
	run.Members[player] = "Escaped"
	run.EscapeOrder += 1
	local first = run.EscapeOrder == 1
	local reward = run.Depth * R.EscapeBonusPerDepth * (if first then 1 + R.FirstOutBonus else 1)
	local added = EconomyService.AddCash(player, reward, "Escape")
	local data = DataService.Get(player)
	if data then
		data.Stats.FloorsEscaped += 1
		data.Stats.DeepestDepth = math.max(data.Stats.DeepestDepth, run.Depth)
		DataService.MarkChanged(player)
	end
	RemoteGuard.FireClient("RunEvent", player, "escaped", { Reward = added, Place = run.EscapeOrder, Depth = run.Depth })
	-- A short "lift ride" on the client, then back to the lobby.
	local index = run.EscapeOrder
	task.delay(2.5, function()
		if player.Parent == Players then
			local char = player.Character
			if char then
				char:PivotTo(lobbyLanding(index))
			end
			RemoteGuard.FireClient("RunEvent", player, "result", { Escaped = true, Reward = added, Depth = run.Depth })
		end
		releaseMember(run, player)
	end)
end

local function cleanup(run: Run)
	for _, conn in run.Conns do
		conn:Disconnect()
	end
	if run.Built then
		run.Built.Model:Destroy()
	end
	if run.ArrivalCab then
		run.ArrivalCab:Destroy()
	end
	if run.ExitCab then
		run.ExitCab:Destroy()
	end
	slots[run.Slot] = nil
end

local function endRun(run: Run)
	if run.Ended then
		return
	end
	run.Ended = true
	for player, state in run.Members do
		if state == "Active" or state == "Riding" then
			fail(run, player, "The floor collapsed!", true)
		end
	end
	-- Give escaped players time to be moved out before the floor disappears.
	task.delay(4, function()
		cleanup(run)
	end)
end

local function stepRun(run: Run)
	local active = 0
	for player, state in run.Members do
		if state ~= "Active" then
			continue
		end
		if player.Parent ~= Players then
			releaseMember(run, player)
			continue
		end
		local root = rootOf(player)
		if not root then
			fail(run, player, "You were knocked out!", false) -- respawn already sends them home
			continue
		end
		if root.Position.Y < run.FloorY - R.FallMargin then
			fail(run, player, "You fell!", true)
			continue
		end
		local exitCab = run.ExitCab
		if exitCab and exitCab:IsInside(root.Position) then
			escape(run, player)
			continue
		end
		active += 1
	end
	if active == 0 or workspace:GetServerTimeNow() >= run.EndsAt then
		local anyRiding = false
		for _, state in run.Members do
			if state == "Riding" then
				anyRiding = true
			end
		end
		if not anyRiding then
			endRun(run)
		end
	end
end

-- Called by ElevatorService once the lobby doors have closed with `party` inside.
function RunManager.StartRun(party: { Player }, lobbyCab: ElevatorCab.Cab)
	lobbyCabRef = lobbyCab
	local slot = freeSlot()
	if not slot then
		for _, p in party do
			RemoteGuard.Notify(p, "All floors are busy. Try again in a moment!", "error")
		end
		return
	end
	nextRunId += 1
	local depth = 1
	local floor = pickFloor(depth)
	local origin = CFrame.new(slot * R.SlotSpacing, R.FloorAltitude, 0)
	local run: Run = {
		Id = nextRunId,
		Slot = slot,
		Depth = depth,
		Floor = floor,
		Built = nil,
		ArrivalCab = nil,
		ExitCab = nil,
		Members = {},
		EscapeOrder = 0,
		EndsAt = math.huge,
		FloorY = origin.Y,
		Ended = false,
		Conns = {},
	}
	slots[slot] = run
	for _, p in party do
		run.Members[p] = "Riding"
		runOf[p] = run
	end

	-- Build the floor while the lobby cab "rides".
	local folder = Instance.new("Folder")
	folder.Name = "Run_" .. run.Id
	folder.Parent = workspace
	local built = floor.Build(origin, depth)
	built.Model.Parent = folder
	run.Built = { Model = folder, Tick = built.Tick }
	built.Model.Parent = folder
	local arrival = ElevatorCab.new(built.ArrivalOrigin, "ArrivalCab", folder)
	arrival:SetDoors(false, true)
	arrival:SetDial("FLOOR " .. depth, Color3.fromRGB(255, 80, 60))
	run.ArrivalCab = arrival
	local exitCab = ElevatorCab.new(built.ExitOrigin, "ExitLift", folder)
	exitCab:SetDoors(true, true)
	exitCab:SetDial("EXIT LIFT")
	exitCab:SetInfo("STEP INSIDE TO ESCAPE")
	run.ExitCab = exitCab

	send(run, "depart", { Duration = E.RideTime })
	for p in run.Members do
		task.spawn(function()
			pcall(p.RequestStreamAroundAsync, p, built.ArrivalOrigin.Position, 5)
		end)
	end
	task.wait(E.RideTime)

	-- Arrive: move each rider to the same spot in the arrival cab.
	for player in run.Members do
		local root = rootOf(player)
		if player.Parent ~= Players or not root then
			releaseMember(run, player)
			continue
		end
		local char = player.Character :: Model
		char:PivotTo(ElevatorCab.Transfer(lobbyCab, arrival, root.CFrame))
		run.Members[player] = "Active"
	end
	if next(run.Members) == nil then
		endRun(run)
		return
	end

	run.EndsAt = workspace:GetServerTimeNow() + floor.Duration + E.DoorTime
	send(run, "arrive", {
		Name = floor.Name,
		Hint = floor.Hint,
		Warning = floor.Warning,
		Depth = depth,
		EndsAt = run.EndsAt,
	})
	arrival:SetDoors(true)

	-- Run loop
	task.spawn(function()
		local last = os.clock()
		while not run.Ended do
			task.wait(0.25)
			local now = os.clock()
			local tick = run.Built and run.Built.Tick
			if tick then
				local ok, err = pcall(tick, now - last)
				if not ok then
					warn("[RunManager] floor tick error: " .. tostring(err))
				end
			end
			last = now
			stepRun(run)
		end
	end)
end

function RunManager.Init()
	Players.PlayerRemoving:Connect(function(player)
		local run = runOf[player]
		if run then
			releaseMember(run, player)
		end
	end)
	-- Pressing HOME during a run counts as giving up on the floor.
	table.insert(BaseService.GoHomeHooks, function(player: Player)
		local run = runOf[player]
		if run then
			fail(run, player, "You gave up and went home.", false)
		end
	end)
end

return RunManager
