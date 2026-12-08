--!strict
-- ReelRushService: the Reel Rush arcade timing cabinet, judged by the server.
--
-- COMPLIANCE: this replaces slot machines (see docs/COMPLIANCE.md). Every reel spins at a
-- fixed, visible speed and the player stops it by tapping. The score depends only on how close
-- the stop lands to the shown target symbol. Nothing is wagered, and the result is NOT random.
-- The reels' start offsets and targets are chosen at random, but they are shown to the player
-- before the round starts, like the next piece in an arcade puzzle.
--
-- Anti-cheat:
--   * The client sends only "stop reel i at my server-synced time t".
--   * The server clamps t to [now - allowedLag, now], so the client can't stop in the future,
--     and lag compensation is capped by Config.ReelRush.MaxLagCompensation.
--   * Reels can only be stopped once, only during the active round, and only by the seated player.
--   * The server computes every point, XP and Glow amount.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local ReelMath = require(ReplicatedStorage.Shared.ReelMath)

local DataService = require(script.Parent.DataService)
local LeaderboardService = require(script.Parent.LeaderboardService)
local ProgressionService = require(script.Parent.ProgressionService)
local RemoteGuard = require(script.Parent.RemoteGuard)

local ReelRushService = {}

local CABINET_TAG = "ReelRushCabinet"
local COUNTDOWN = 1.5 -- seconds between round announce and reels starting
local cfg = Config.ReelRush
local SYMBOL_COUNT = #cfg.Symbols

type Session = {
	Player: Player,
	Cabinet: Instance,
	RoundId: number,
	Active: boolean,
	StartTime: number,
	Offsets: { number },
	Speeds: { number },
	Targets: { number },
	Stopped: { [number]: boolean },
	Points: { number },
	Grades: { string },
	LastRoundEnd: number,
}

local sessions: { [Player]: Session } = {}
local occupiedBy: { [Instance]: Player } = {}
local rng = Random.new()

local function cabinetAnchor(cabinet: Instance): BasePart?
	if cabinet:IsA("BasePart") then
		return cabinet
	elseif cabinet:IsA("Model") then
		return cabinet.PrimaryPart or cabinet:FindFirstChildWhichIsA("BasePart")
	end
	return nil
end

local function getPrompt(cabinet: Instance): ProximityPrompt?
	local anchor = cabinetAnchor(cabinet)
	return anchor and anchor:FindFirstChild("ReelRushPrompt") :: ProximityPrompt?
end

local function closeSession(player: Player, reason: string?)
	local s = sessions[player]
	if not s then
		return
	end
	sessions[player] = nil
	occupiedBy[s.Cabinet] = nil
	local prompt = getPrompt(s.Cabinet)
	if prompt then
		prompt.Enabled = true
	end
	RemoteGuard.FireClient("ReelRushClosed", player, reason or "closed")
end

local function finishRound(s: Session)
	if not s.Active then
		return
	end
	s.Active = false
	s.LastRoundEnd = os.clock()

	local total = 0
	local perfects = 0
	for i = 1, cfg.ReelCount do
		total += s.Points[i] or 0
		if s.Grades[i] == "Perfect" then
			perfects += 1
		end
	end
	if perfects == cfg.ReelCount then
		total += cfg.AllPerfectBonus
	end

	local player = s.Player
	local data = DataService.Get(player)
	local newBest = false
	if data then
		data.Stats.ReelRushRounds += 1
		data.Stats.ReelRushPerfects += perfects
		if total > data.Stats.ReelRushBest then
			data.Stats.ReelRushBest = total
			newBest = true
		end
	end

	local xp = math.floor(total * cfg.XpPerPoint)
	local glow = ProgressionService.AddGlow(player, total * cfg.GlowPerPoint, true)
	ProgressionService.AddXp(player, xp)
	LeaderboardService.SubmitReelRush(player, total)
	DataService.MarkChanged(player)

	RemoteGuard.FireClient("ReelRushRoundEnded", player, {
		RoundId = s.RoundId,
		Total = total,
		Grades = s.Grades,
		AllPerfect = perfects == cfg.ReelCount,
		Xp = xp,
		Glow = glow,
		Best = data and data.Stats.ReelRushBest or total,
		NewBest = newBest,
	})
end

local function startRound(s: Session)
	s.RoundId += 1
	s.Active = true
	s.StartTime = workspace:GetServerTimeNow() + COUNTDOWN
	s.Stopped, s.Points, s.Grades = {}, {}, {}
	s.Offsets, s.Speeds, s.Targets = {}, {}, {}
	for i = 1, cfg.ReelCount do
		s.Offsets[i] = rng:NextNumber(0, SYMBOL_COUNT)
		s.Speeds[i] = cfg.ReelSpeeds[i] or cfg.ReelSpeeds[#cfg.ReelSpeeds]
		s.Targets[i] = rng:NextInteger(0, SYMBOL_COUNT - 1)
		s.Grades[i] = "Miss"
		s.Points[i] = 0
	end

	RemoteGuard.FireClient("ReelRushRoundStarted", s.Player, {
		RoundId = s.RoundId,
		StartTime = s.StartTime,
		Offsets = s.Offsets,
		Speeds = s.Speeds,
		Targets = s.Targets,
	})

	local roundId = s.RoundId
	task.delay(COUNTDOWN + cfg.RoundTimeout, function()
		if sessions[s.Player] == s and s.RoundId == roundId and s.Active then
			finishRound(s)
		end
	end)
end

local function onStop(player: Player, reelIndex: number, clientTime: number)
	local s = sessions[player]
	if not s or not s.Active or reelIndex > cfg.ReelCount or s.Stopped[reelIndex] then
		return
	end
	local now = workspace:GetServerTimeNow()
	if now < s.StartTime then
		return -- still counting down
	end

	-- Allow the measured network delay, capped, and never a time in the future.
	local ping = 0
	pcall(function()
		ping = player:GetNetworkPing()
	end)
	local allowedLag = math.clamp(ping + 0.05, 0.05, cfg.MaxLagCompensation)
	local stopTime = math.clamp(clientTime, math.max(s.StartTime, now - allowedLag), now)

	local pos = ReelMath.Position(s.Offsets[reelIndex], s.Speeds[reelIndex], s.StartTime, stopTime, SYMBOL_COUNT)
	local dist = ReelMath.CircularDistance(pos, s.Targets[reelIndex], SYMBOL_COUNT)
	local points, grade = ReelMath.Score(dist, cfg)

	s.Stopped[reelIndex] = true
	s.Points[reelIndex] = points
	s.Grades[reelIndex] = grade

	RemoteGuard.FireClient("ReelRushReelStopped", player, {
		RoundId = s.RoundId,
		Reel = reelIndex,
		Position = pos,
		Grade = grade,
		Points = points,
	})

	for i = 1, cfg.ReelCount do
		if not s.Stopped[i] then
			return
		end
	end
	finishRound(s)
end

local function onAction(player: Player, action: string)
	local s = sessions[player]
	if not s then
		return
	end
	if action == "leave" then
		closeSession(player, "left")
	elseif action == "again" then
		if s.Active or os.clock() - s.LastRoundEnd < cfg.CooldownSeconds then
			return
		end
		startRound(s)
	end
end

local function openSession(player: Player, cabinet: Instance)
	if sessions[player] or occupiedBy[cabinet] then
		return
	end
	if not DataService.Get(player) then
		RemoteGuard.Notify(player, "Still loading your profile…", "info")
		return
	end
	local s: Session = {
		Player = player,
		Cabinet = cabinet,
		RoundId = 0,
		Active = false,
		StartTime = 0,
		Offsets = {},
		Speeds = {},
		Targets = {},
		Stopped = {},
		Points = {},
		Grades = {},
		LastRoundEnd = 0,
	}
	sessions[player] = s
	occupiedBy[cabinet] = player
	local prompt = getPrompt(cabinet)
	if prompt then
		prompt.Enabled = false
	end
	startRound(s)
end

local function setupCabinet(cabinet: Instance)
	local anchor = cabinetAnchor(cabinet)
	if not anchor or anchor:FindFirstChild("ReelRushPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "ReelRushPrompt"
	prompt.ActionText = "Play Reel Rush"
	prompt.ObjectText = "Arcade Timing Cabinet"
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = cfg.PromptDistance
	prompt.RequiresLineOfSight = false
	prompt.Parent = anchor
	prompt.Triggered:Connect(function(player)
		openSession(player, cabinet)
	end)
end

function ReelRushService.Init()
	RemoteGuard.OnEvent("ReelRushStop", onStop)
	RemoteGuard.OnEvent("ReelRushAction", onAction)

	for _, cabinet in CollectionService:GetTagged(CABINET_TAG) do
		setupCabinet(cabinet)
	end
	CollectionService:GetInstanceAddedSignal(CABINET_TAG):Connect(setupCabinet)
	CollectionService:GetInstanceRemovedSignal(CABINET_TAG):Connect(function(cabinet)
		local p = occupiedBy[cabinet]
		if p then
			closeSession(p, "cabinet removed")
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		closeSession(player)
	end)

	-- Close sessions for players who walk away or respawn.
	task.spawn(function()
		while true do
			task.wait(1)
			for player, s in sessions do
				local anchor = cabinetAnchor(s.Cabinet)
				local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
				if not anchor or not root or (root.Position - anchor.Position).Magnitude > cfg.PromptDistance * 2 then
					closeSession(player, "walked away")
				end
			end
		end
	end)
end

return ReelRushService
