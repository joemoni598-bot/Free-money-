--!strict
-- ReelRushController: the Reel Rush cabinet screen.
-- The reels are drawn with the same ReelMath the server uses for judging, synced through
-- workspace:GetServerTimeNow(). The client only sends "stop reel i at time t". Once a reel
-- stops, the client snaps it to the position the server sends back.
-- Controls: STOP button / tap, Space, or gamepad ButtonA.

local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local ReelMath = require(ReplicatedStorage.Shared.ReelMath)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Theme = require(script.Parent.Parent.UI.Theme)
local HudController = require(script.Parent.HudController)

local ReelRushController = {}

local C = Theme.Colors
local cfg = Config.ReelRush
local N = #cfg.Symbols
local VISIBLE = 5 -- labels per reel: 2 above, center, 2 below

type ReelView = {
	Frame: Frame,
	Labels: { TextLabel },
	Target: TextLabel,
	Grade: TextLabel,
	StoppedAt: number?,
}

local gui: ScreenGui
local reels: { ReelView } = {}
local stopButton: TextButton
local againButton: TextButton
local leaveButton: TextButton
local infoLabel: TextLabel
local resultLabel: TextLabel

local round: { [string]: any }? = nil
local renderConn: RBXScriptConnection? = nil

local GRADE_COLORS = { Perfect = C.Gold, Great = C.Blue, Good = C.Good, Miss = C.Bad }

local function drawReel(i: number, pos: number)
	local view = reels[i]
	local base = math.floor(pos)
	local frac = pos - base
	local cell = 1 / 3 -- each symbol is a third of the reel window's height
	for j = 1, VISIBLE do
		local offset = j - 3 -- -2..2
		local symbolIndex = (base - offset) % N -- symbols move downward as pos increases
		local label = view.Labels[j]
		label.Text = cfg.Symbols[symbolIndex + 1]
		label.TextColor3 = cfg.SymbolColors[symbolIndex + 1]
		label.Position = UDim2.fromScale(0.5, 0.5 + (frac + offset) * cell)
	end
end

local function nextUnstopped(): number?
	if not round then
		return nil
	end
	for i = 1, cfg.ReelCount do
		if not round.Stopped[i] and not round.Pending[i] then
			return i
		end
	end
	return nil
end

local function pressStop()
	local r = round
	if not r or not r.Active then
		return
	end
	local now = workspace:GetServerTimeNow()
	if now < r.StartTime then
		return
	end
	local i = nextUnstopped()
	if not i then
		return
	end
	r.Pending[i] = true
	Theme.play("Stop");
	(Remotes.Get("ReelRushStop") :: RemoteEvent):FireServer(i, now)
end

local function onRender()
	local r = round
	if not r then
		return
	end
	local now = workspace:GetServerTimeNow()
	for i = 1, cfg.ReelCount do
		local view = reels[i]
		if view.StoppedAt then
			drawReel(i, view.StoppedAt)
		else
			drawReel(i, ReelMath.Position(r.Offsets[i], r.Speeds[i], r.StartTime, now, N))
		end
	end
	if r.Active then
		local wait = r.StartTime - now
		infoLabel.Text = if wait > 0 then ("Get ready… %.1f"):format(wait) else "Stop each reel on its target!"
	end
end

local function setOpen(open: boolean)
	gui.Enabled = open
	if open then
		if not renderConn then
			renderConn = RunService.RenderStepped:Connect(onRender)
		end
		ContextActionService:BindAction("ReelRushStop", function(_, state)
			if state == Enum.UserInputState.Begin then
				pressStop()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
	else
		if renderConn then
			renderConn:Disconnect()
			renderConn = nil
		end
		ContextActionService:UnbindAction("ReelRushStop")
		round = nil
	end
end

local function onRoundStarted(info: { [string]: any })
	round = {
		RoundId = info.RoundId,
		StartTime = info.StartTime,
		Offsets = info.Offsets,
		Speeds = info.Speeds,
		Targets = info.Targets,
		Stopped = {},
		Pending = {},
		Active = true,
	}
	for i, view in reels do
		view.StoppedAt = nil
		local t = info.Targets[i]
		view.Target.Text = "TARGET  " .. cfg.Symbols[t + 1]
		view.Target.TextColor3 = cfg.SymbolColors[t + 1]
		view.Grade.Text = ""
	end
	resultLabel.Text = ""
	stopButton.Visible = true
	againButton.Visible = false
	setOpen(true)
end

local function onReelStopped(info: { [string]: any })
	local r = round
	if not r or info.RoundId ~= r.RoundId then
		return
	end
	r.Stopped[info.Reel] = true
	local view = reels[info.Reel]
	view.StoppedAt = info.Position
	view.Grade.Text = ("%s  +%d"):format(string.upper(info.Grade), info.Points)
	view.Grade.TextColor3 = GRADE_COLORS[info.Grade] or C.White
	local scale = view.Grade:FindFirstChildOfClass("UIScale") :: UIScale
	scale.Scale = 1.6
	TweenService:Create(scale, TweenInfo.new(0.3, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	if info.Grade == "Perfect" then
		Theme.play("Perfect")
	end
end

local function onRoundEnded(info: { [string]: any })
	local r = round
	if not r or info.RoundId ~= r.RoundId then
		return
	end
	r.Active = false
	stopButton.Visible = false
	againButton.Visible = true
	infoLabel.Text = if info.AllPerfect then "ALL PERFECT! +" .. cfg.AllPerfectBonus .. " bonus" else "Round complete"
	resultLabel.Text = ("SCORE %d%s\n+%d XP   +%s %s"):format(
		info.Total,
		if info.NewBest then "  ·  NEW BEST!" else ("  ·  best " .. info.Best),
		info.Xp,
		Config.Currency.Symbol,
		HudController.Abbreviate(info.Glow)
	)
	resultLabel.TextColor3 = if info.NewBest then C.Gold else C.White
end

local function build()
	local _, panel, content = Theme.modal("ReelRush", "REEL RUSH", 1.35)
	gui = content:FindFirstAncestorOfClass("ScreenGui") :: ScreenGui
	-- The cabinet uses Leave (which tells the server) in place of the generic close button.
	local close = panel:FindFirstChild("Close") :: TextButton
	close.Visible = false

	infoLabel = Theme.label({
		TextColor3 = C.Muted,
		Size = UDim2.fromScale(1, 0.07),
		Text = "",
		Parent = content,
	})

	local reelRow = Theme.make("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0, 0.09),
		Size = UDim2.fromScale(1, 0.58),
		Parent = content,
	})
	local width = 1 / cfg.ReelCount
	for i = 1, cfg.ReelCount do
		local col = Theme.make("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromScale((i - 1) * width + 0.01, 0),
			Size = UDim2.fromScale(width - 0.02, 1),
			Parent = reelRow,
		})
		local target = Theme.label({
			Font = Theme.FontBold,
			Size = UDim2.fromScale(1, 0.13),
			Text = "",
			Parent = col,
		})
		local window = Theme.make("Frame", {
			BackgroundColor3 = C.Void,
			ClipsDescendants = true,
			Position = UDim2.fromScale(0, 0.15),
			Size = UDim2.fromScale(1, 0.7),
			Parent = col,
		}, { Theme.corner(0.08), Theme.stroke(C.Gold, 2) })
		-- Center line marks the stop target zone.
		Theme.make("Frame", {
			BackgroundColor3 = C.Gold,
			BackgroundTransparency = 0.75,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1 / 3),
			ZIndex = 0,
			Parent = window,
		})
		local labels = {}
		for j = 1, VISIBLE do
			labels[j] = Theme.label({
				Font = Theme.FontBold,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromScale(0.9, 1 / 3),
				Text = "",
				ZIndex = 2,
				Parent = window,
			})
		end
		local grade = Theme.label({
			Font = Theme.FontBold,
			Position = UDim2.fromScale(0, 0.87),
			Size = UDim2.fromScale(1, 0.13),
			Text = "",
			Parent = col,
		})
		Theme.make("UIScale", { Parent = grade })
		reels[i] = { Frame = window, Labels = labels, Target = target, Grade = grade, StoppedAt = nil }
	end

	resultLabel = Theme.label({
		Font = Theme.FontBold,
		Position = UDim2.fromScale(0, 0.68),
		Size = UDim2.fromScale(1, 0.14),
		Text = "",
		Parent = content,
	})

	local actionRemote = Remotes.Get("ReelRushAction") :: RemoteEvent
	stopButton = Theme.button({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.84),
		Size = UDim2.fromScale(0.42, 0.15),
		Accent = C.Gold,
		Text = "STOP",
		TextColor3 = C.Void,
		Parent = content,
	}, pressStop)
	againButton = Theme.button({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.84),
		Size = UDim2.fromScale(0.42, 0.15),
		Accent = C.Good,
		Text = "PLAY AGAIN",
		TextColor3 = C.Void,
		Visible = false,
		Parent = content,
	}, function()
		actionRemote:FireServer("again")
	end)
	leaveButton = Theme.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0.86),
		Size = UDim2.fromScale(0.2, 0.11),
		Accent = C.Bad,
		Text = "LEAVE",
		Parent = content,
	}, function()
		actionRemote:FireServer("leave")
		setOpen(false)
	end)
end

function ReelRushController.Init()
	build();
	(Remotes.Get("ReelRushRoundStarted") :: RemoteEvent).OnClientEvent:Connect(onRoundStarted);
	(Remotes.Get("ReelRushReelStopped") :: RemoteEvent).OnClientEvent:Connect(onReelStopped);
	(Remotes.Get("ReelRushRoundEnded") :: RemoteEvent).OnClientEvent:Connect(onRoundEnded);
	(Remotes.Get("ReelRushClosed") :: RemoteEvent).OnClientEvent:Connect(function()
		setOpen(false)
	end)
end

return ReelRushController
