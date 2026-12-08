--!strict
-- RunManager: elevator runs, one floor at a time.
--
-- A RUN is a party travelling down through floors. Each floor works like this:
--   1. Reserve a floor slot high above the lobby. Pick a floor for this depth (never the same one
--      twice in a row) and maybe a modifier. Build it with its arrival cab and Exit Lift.
--   2. Riders feel the ride (client FX) while the floor streams in. Then they're moved to the same spot
--      in the arrival cab and the doors open.
--   3. Four times a second: hazards tick; walking into the Exit Lift = ESCAPED (Cash bonus);
--      knocked out, fallen, hit by a hazard, or HOME pressed = FAILED.
--   4. The FIRST escape starts the lift timer: the Exit Lift leaves in Config.Run.LiftWait seconds.
--      Escaped players choose GO DEEPER (stay in the lift) or GO HOME (back to the lobby now).
--   5. When the lift leaves (timer, or everyone has finished and chosen): anyone still out on the floor
--      fails, and the Go Deeper group rides down to depth + 1. The floor is cleaned up.
--
-- EGGS (Phase 4, EggService): eggs spawn on each floor. Carry them out and GO HOME to bank them on your
-- Egg Shelf. GO DEEPER keeps them on your back, at risk. Failing a floor drops everything you carry
-- (teammates still on the floor can grab it). Your base and your banked eggs are never at risk here.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local BaseService = require(script.Parent.BaseService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local EggService = require(script.Parent.EggService)
local RemoteGuard = require(script.Parent.RemoteGuard)
local ElevatorCab = require(script.Parent.Parent.Lib.ElevatorCab)

local FloorsFolder = script.Parent.Parent.Floors
local Catalog = require(FloorsFolder:WaitForChild("Catalog") :: ModuleScript)
local Modifiers = require(FloorsFolder:WaitForChild("Modifiers") :: ModuleScript)

local RunManager = {}

local R = Config.Run
local E = Config.Elevator

type MemberState = "Riding" | "Active" | "Escaped" | "Failed"

type Run = {
	Id: number,
	Slot: number,
	Depth: number,
	FloorId: string,
	Floor: any,
	Built: { [string]: any }?,
	Folder: Folder?,
	ArrivalCab: ElevatorCab.Cab?,
	ExitCab: ElevatorCab.Cab?,
	Modifier: Modifiers.Modifier?,
	EggContext: EggService.FloorContext?,
	Members: { [Player]: MemberState },
	Choices: { [Player]: string },
	EscapeOrder: number,
	EndsAt: number,
	LiftLeavesAt: number,
	FloorY: number,
	Departing: boolean,
	Ended: boolean,
}

local slots: { [number]: Run? } = {}
local runOf: { [Player]: Run } = {}
local nextRunId = 0
local lobbyCabRef: ElevatorCab.Cab? = nil
local floorModules: { [string]: any } = {}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
local function rootOf(player: Player): BasePart?
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not char or not hum or hum.Health <= 0 then
		return nil
	end
	return char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function humanoidOf(player: Player): Humanoid?
	local char = player.Character
	return char and char:FindFirstChildOfClass("Humanoid")
end

local function sendTo(player: Player, kind: string, data: { [string]: any }?)
	RemoteGuard.FireClient("RunEvent", player, kind, data or {})
end

local function sendAll(run: Run, kind: string, data: { [string]: any }?, onlyState: MemberState?)
	for player, state in run.Members do
		if not onlyState or state == onlyState then
			sendTo(player, kind, data)
		end
	end
end

local function activePlayers(run: Run): { Player }
	local list = {}
	for player, state in run.Members do
		if state == "Active" then
			table.insert(list, player)
		end
	end
	return list
end

function RunManager.IsInRun(player: Player): boolean
	return runOf[player] ~= nil
end

local function loadFloor(id: string): any
	local m = floorModules[id]
	if not m then
		m = require(FloorsFolder:WaitForChild(id) :: ModuleScript)
		floorModules[id] = m
	end
	return m
end

-- Weighted pick for this depth, never repeating the previous floor. New players get the tutorial.
local function pickFloor(depth: number, lastFloorId: string?, party: { Player }): string
	if depth == 1 then
		for _, p in party do
			local data = DataService.Get(p)
			if data and data.Stats.FloorsEscaped == 0 then
				return "WaitingRoom"
			end
		end
	end
	local pool, total = {}, 0
	for _, entry in Catalog do
		local fits = entry.Weight > 0
			and depth >= entry.MinDepth
			and (entry.MaxDepth == nil or depth <= entry.MaxDepth)
			and entry.Module ~= lastFloorId
		if fits then
			table.insert(pool, entry)
			total += entry.Weight
		end
	end
	if #pool == 0 then
		return "WaitingRoom"
	end
	local roll = math.random() * total
	for _, entry in pool do
		roll -= entry.Weight
		if roll <= 0 then
			return entry.Module
		end
	end
	return pool[#pool].Module
end

local function pickModifier(depth: number): Modifiers.Modifier?
	if depth < R.ModifierMinDepth or math.random() > R.ModifierChance then
		return nil
	end
	return Modifiers[math.random(1, #Modifiers)]
end

local function freeSlot(): number?
	for i = 1, R.MaxSlots do
		if not slots[i] then
			return i
		end
	end
	return nil
end

local function applyModifier(run: Run, player: Player, on: boolean)
	local mod = run.Modifier
	local hum = humanoidOf(player)
	if not mod or not hum then
		return
	end
	local fn = if on then mod.Apply else mod.Restore
	if fn then
		pcall(fn, hum)
	end
end

local function releaseMember(run: Run, player: Player)
	applyModifier(run, player, false)
	EggService.SetFloor(player, nil)
	run.Members[player] = nil
	run.Choices[player] = nil
	if runOf[player] == run then
		runOf[player] = nil
	end
end

local function lobbyLanding(index: number): CFrame
	local cab = lobbyCabRef
	if cab then
		return cab:OutsideSpot() * CFrame.new((index % 4 - 1.5) * 3, 0, -(index // 4) * 3)
	end
	return CFrame.new(0, 5, 30)
end

--------------------------------------------------------------------------------
-- Outcomes
--------------------------------------------------------------------------------
local function fail(run: Run, player: Player, reason: string, sendHome: boolean)
	local state = run.Members[player]
	if state ~= "Active" and state ~= "Riding" then
		return
	end
	run.Members[player] = "Failed"
	-- Carried eggs drop where you were, unless you fell off the floor (then they're gone).
	local root = rootOf(player)
	EggService.LoseAll(player, root ~= nil and root.Position.Y > run.FloorY - 10)
	sendTo(player, "result", { Escaped = false, Reason = reason, Depth = run.Depth })
	releaseMember(run, player)
	if sendHome then
		BaseService.SendHome(player)
	end
end

-- Escaped player goes back to the lobby (Go Home, or the lift left without a choice).
local function goHome(run: Run, player: Player, landingIndex: number)
	local char = player.Character
	if char and player.Parent == Players then
		char:PivotTo(lobbyLanding(landingIndex))
	end
	sendTo(player, "result", { Escaped = true, Depth = run.Depth, WentHome = true })
	releaseMember(run, player)
	EggService.Bank(player)
end

local function escape(run: Run, player: Player)
	if run.Members[player] ~= "Active" then
		return
	end
	run.Members[player] = "Escaped"
	EggService.SetFloor(player, nil) -- safe in the lift: no dropping, no picking up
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

	if first then
		-- The lift won't wait forever: everyone still on the floor now has LiftWait seconds.
		run.LiftLeavesAt = math.min(run.EndsAt, workspace:GetServerTimeNow() + R.LiftWait)
		sendAll(run, "liftleaving", { LeavesAt = run.LiftLeavesAt, By = player.DisplayName }, "Active")
	end
	sendTo(player, "escaped", {
		Reward = added,
		Place = run.EscapeOrder,
		Depth = run.Depth,
		NextDepth = run.Depth + 1,
		LeavesAt = run.LiftLeavesAt,
	})
end

--------------------------------------------------------------------------------
-- Floor lifecycle
--------------------------------------------------------------------------------
local function cleanup(run: Run)
	run.Ended = true
	local built = run.Built
	if built and built.Cleanup then
		pcall(built.Cleanup)
	end
	if run.Folder then
		run.Folder:Destroy()
	end
	slots[run.Slot] = nil
end

local startFloor: (party: { Player }, fromCab: ElevatorCab.Cab, depth: number, lastFloorId: string?) -> ()

-- The Exit Lift leaves: strand the stragglers, send Go Home choosers back, take the rest deeper.
local function depart(run: Run)
	if run.Departing then
		return
	end
	run.Departing = true
	local collapsed = workspace:GetServerTimeNow() >= run.EndsAt
	for _, player in activePlayers(run) do
		fail(run, player, if collapsed then "The floor collapsed!" else "The Exit Lift left without you!", true)
	end

	local exitCab = run.ExitCab :: ElevatorCab.Cab
	exitCab:SetDial("GOING DOWN", Color3.fromRGB(255, 80, 60))
	exitCab:SetDoors(false)

	local deeper: { Player } = {}
	local homeIndex = 0
	for player, state in run.Members do
		if state ~= "Escaped" then
			continue
		end
		local root = rootOf(player)
		if run.Choices[player] == "deeper" and root and exitCab:IsInside(root.Position) then
			table.insert(deeper, player)
		else
			homeIndex += 1
			goHome(run, player, homeIndex)
		end
	end

	if #deeper > 0 then
		for _, p in deeper do
			applyModifier(run, p, false)
			run.Members[p] = nil
			run.Choices[p] = nil
			runOf[p] = nil -- startFloor claims them for the next run
		end
		task.spawn(startFloor, deeper, exitCab, run.Depth + 1, run.FloorId)
		-- Keep this floor (and its Exit Lift) until the riders have been moved out of it.
		task.delay(E.RideTime + 3, cleanup, run)
	else
		task.delay(2, cleanup, run)
	end
end

local function stepRun(run: Run)
	if run.Departing then
		return
	end
	local now = workspace:GetServerTimeNow()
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
			fail(run, player, "You were knocked out!", false) -- respawning already sends them home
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

	-- Everyone left is in the lift and has made a choice → no reason to wait.
	local allChosen = true
	local anyLeft = false
	for player, state in run.Members do
		anyLeft = true
		if state == "Escaped" and not run.Choices[player] then
			allChosen = false
		end
	end
	if not anyLeft then
		run.Departing = true
		task.delay(2, cleanup, run)
		return
	end
	if now >= run.EndsAt or now >= run.LiftLeavesAt or (active == 0 and allChosen) then
		task.spawn(depart, run)
	end
end

startFloor = function(party: { Player }, fromCab: ElevatorCab.Cab, depth: number, lastFloorId: string?)
	local slot = freeSlot()
	if not slot then
		for i, p in party do
			RemoteGuard.Notify(p, "All floors are busy right now. Try again in a moment!", "error")
			local char = p.Character
			if char then
				char:PivotTo(lobbyLanding(i))
			end
		end
		return
	end
	nextRunId += 1
	local floorId = pickFloor(depth, lastFloorId, party)
	local floor = loadFloor(floorId)
	local modifier = pickModifier(depth)
	local origin = CFrame.new(slot * R.SlotSpacing, R.FloorAltitude, 0)

	local run: Run = {
		Id = nextRunId,
		Slot = slot,
		Depth = depth,
		FloorId = floorId,
		Floor = floor,
		Built = nil,
		Folder = nil,
		ArrivalCab = nil,
		ExitCab = nil,
		Modifier = modifier,
		EggContext = nil,
		Members = {},
		Choices = {},
		EscapeOrder = 0,
		EndsAt = math.huge,
		LiftLeavesAt = math.huge,
		FloorY = origin.Y,
		Departing = false,
		Ended = false,
	}
	slots[slot] = run
	for _, p in party do
		run.Members[p] = "Riding"
		runOf[p] = run
	end

	sendAll(run, "depart", { Duration = E.RideTime, Depth = depth })

	-- Build the floor while the riders are "travelling".
	local folder = Instance.new("Folder")
	folder.Name = ("Run_%d_Depth%d"):format(run.Id, depth)
	folder.Parent = workspace
	run.Folder = folder
	local ctx = {
		Depth = depth,
		Band = R.Band(depth),
		Rng = Random.new(),
		Active = function()
			return activePlayers(run)
		end,
		RootOf = rootOf,
		Fail = function(player: Player, reason: string)
			if not run.Departing then
				fail(run, player, reason, true)
			end
		end,
	}
	local ok, built = pcall(floor.Build, origin, ctx)
	if not ok then
		warn(("[RunManager] floor %s failed to build: %s"):format(floorId, tostring(built)))
		folder:Destroy()
		slots[slot] = nil
		for i, p in party do
			releaseMember(run, p)
			local char = p.Character
			if char then
				char:PivotTo(lobbyLanding(i))
			end
			RemoteGuard.Notify(p, "The elevator got stuck! Sending you back.", "error")
		end
		return
	end
	run.Built = built
	built.Model.Parent = folder

	-- Eggs go down while the riders are still travelling, so they're there when the doors open.
	local eggCtx: EggService.FloorContext = {
		Parent = folder,
		Band = ctx.Band,
		Depth = depth,
		CanPickup = function(p: Player)
			return run.Members[p] == "Active" and not run.Departing
		end,
	}
	run.EggContext = eggCtx
	local okEggs, eggErr = pcall(EggService.SpawnOnFloor, built.EggSpots or {}, eggCtx, #party)
	if not okEggs then
		warn("[RunManager] egg spawn error: " .. tostring(eggErr))
	end

	local arrival = ElevatorCab.new(built.ArrivalOrigin, "ArrivalCab", folder)
	arrival:SetDoors(false, true)
	arrival:SetDial("FLOOR " .. depth, Color3.fromRGB(255, 80, 60))
	run.ArrivalCab = arrival
	local exitCab = ElevatorCab.new(built.ExitOrigin, "ExitLift", folder)
	exitCab:SetDoors(true, true)
	exitCab:SetDial("EXIT LIFT")
	exitCab:SetInfo("STEP INSIDE TO ESCAPE")
	run.ExitCab = exitCab

	for p in run.Members do
		task.spawn(function()
			pcall(p.RequestStreamAroundAsync, p, built.ArrivalOrigin.Position, 5)
		end)
	end
	task.wait(E.RideTime)

	-- Arrive: same spot in the arrival cab (or a free spot if they somehow weren't inside the old one).
	local index = 0
	for player in run.Members do
		local root = rootOf(player)
		if player.Parent ~= Players or not root then
			releaseMember(run, player)
			continue
		end
		index += 1
		local char = player.Character :: Model
		if fromCab:IsInside(root.Position) then
			char:PivotTo(ElevatorCab.Transfer(fromCab, arrival, root.CFrame))
		else
			char:PivotTo(arrival:SpotFor(index))
		end
		run.Members[player] = "Active"
		applyModifier(run, player, true)
		EggService.SetFloor(player, eggCtx)
	end
	if next(run.Members) == nil then
		cleanup(run)
		return
	end

	local duration = built.Duration * (if modifier and modifier.DurationScale then modifier.DurationScale else 1)
	run.EndsAt = workspace:GetServerTimeNow() + duration + E.DoorTime
	sendAll(run, "arrive", {
		Name = floor.Name,
		Hint = floor.Hint,
		Warning = if modifier then modifier.Warning else floor.Warning,
		Modifier = if modifier then modifier.Id else nil,
		ModifierName = if modifier then modifier.Name else nil,
		Depth = depth,
		EndsAt = run.EndsAt,
	})
	task.spawn(function()
		arrival:SetDoors(true)
	end)
	if built.Start then
		local okStart, err = pcall(built.Start)
		if not okStart then
			warn("[RunManager] floor start error: " .. tostring(err))
		end
	end

	task.spawn(function()
		local last = os.clock()
		while not run.Ended and not run.Departing do
			task.wait(0.25)
			local now = os.clock()
			local tick = built.Tick
			if tick then
				local okTick, err = pcall(tick, now - last)
				if not okTick then
					warn("[RunManager] floor tick error: " .. tostring(err))
				end
			end
			last = now
			stepRun(run)
		end
	end)
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

-- Called by ElevatorService once the lobby doors have closed with `party` inside.
function RunManager.StartRun(party: { Player }, lobbyCab: ElevatorCab.Cab)
	lobbyCabRef = lobbyCab
	startFloor(party, lobbyCab, 1, nil)
end

function RunManager.Init()
	-- Leaving mid-run: escaped players keep their eggs (banked before the save); anyone still on the
	-- floor drops theirs for the rest of the party.
	table.insert(DataService.ReleaseHooks, function(player: Player)
		local run = runOf[player]
		if not run then
			return
		end
		if run.Members[player] == "Escaped" then
			EggService.Bank(player)
		else
			EggService.LoseAll(player, true)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		local run = runOf[player]
		if run then
			releaseMember(run, player)
		end
	end)

	RemoteGuard.OnEvent("RunChoice", function(player: Player, choice: string)
		local run = runOf[player]
		if not run or run.Members[player] ~= "Escaped" or run.Departing or run.Choices[player] then
			return
		end
		run.Choices[player] = choice
		if choice == "home" then
			goHome(run, player, run.EscapeOrder)
		else
			sendTo(player, "waiting", { LeavesAt = run.LiftLeavesAt, NextDepth = run.Depth + 1 })
		end
	end)

	-- Pressing HOME mid-floor gives up the floor. Pressing it after escaping counts as Go Home.
	table.insert(BaseService.GoHomeHooks, function(player: Player)
		local run = runOf[player]
		if not run then
			return
		end
		if run.Members[player] == "Escaped" then
			sendTo(player, "result", { Escaped = true, Depth = run.Depth, WentHome = true })
			releaseMember(run, player)
			EggService.Bank(player)
		else
			fail(run, player, "You gave up and went home.", false)
		end
	end)
end

return RunManager
