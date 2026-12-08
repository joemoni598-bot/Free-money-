--!strict
-- RichController: the "I'M RICH!" moments on the client.
--   * The I'M RICH! button: your character dives backward into the pile, and everyone sees a
--     speech bubble over your head with your Glow.
--   * Floating "+Glow" pops when you grab coins.
--   * Full-screen coin showers and banners for milestones, Glow Rain and Go Platinum.
--   * Spinning plaza coins (local only, to save server bandwidth).
--   * Overhead rich titles (MILLIONAIRE, TYCOON…) on every player.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Theme = require(script.Parent.Parent.UI.Theme)
local HudController = require(script.Parent.HudController)

local RichController = {}

local C = Theme.Colors
local localPlayer = Players.LocalPlayer
local fxGui: ScreenGui
local lastShout = 0

--------------------------------------------------------------------------------
-- Dive
--------------------------------------------------------------------------------
local function dive()
	local char = localPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum or not root or hum.Health <= 0 or hum.Sit then
		return
	end
	-- The client owns its character's physics, so this replicates to everyone.
	hum.PlatformStand = true
	root.CFrame = root.CFrame * CFrame.Angles(math.rad(35), 0, 0)
	root.AssemblyLinearVelocity = Vector3.new(0, 28, 0) + root.CFrame.LookVector * -10
	root.AssemblyAngularVelocity = root.CFrame.RightVector * 5
	task.delay(3.2, function()
		if hum.Parent then
			hum.PlatformStand = false
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
		end
	end)
end

--------------------------------------------------------------------------------
-- Speech bubble over a player's head
--------------------------------------------------------------------------------
local function showBubble(player: Player, glow: number)
	local head = player.Character and player.Character:FindFirstChild("Head")
	if not head then
		return
	end
	local old = head:FindFirstChild("RichBubble")
	if old then
		old:Destroy()
	end
	local bb = Instance.new("BillboardGui")
	bb.Name = "RichBubble"
	bb.Size = UDim2.fromOffset(260, 110)
	bb.StudsOffset = Vector3.new(0, 4.2, 0)
	bb.AlwaysOnTop = true
	bb.MaxDistance = 150
	bb.LightInfluence = 0
	local bubble = Theme.make("Frame", {
		BackgroundColor3 = C.White,
		Size = UDim2.fromScale(1, 0.72),
		Parent = bb,
	}, { Theme.corner(0.5), Theme.stroke(C.Void, 4) })
	local text = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Void,
		Size = UDim2.fromScale(0.9, 0.62),
		Position = UDim2.fromScale(0.05, 0.06),
		Text = "I'm rich!",
		Parent = bubble,
	})
	text.Rotation = -3
	Theme.label({
		Font = Theme.FontBold,
		TextColor3 = Color3.fromRGB(150, 100, 0),
		Size = UDim2.fromScale(0.9, 0.3),
		Position = UDim2.fromScale(0.05, 0.66),
		Text = Config.Currency.Symbol .. " " .. HudController.Abbreviate(glow),
		Parent = bubble,
	})
	-- Speech-bubble tail
	Theme.make("Frame", {
		BackgroundColor3 = C.White,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.42, 0.74),
		Size = UDim2.fromOffset(24, 24),
		Rotation = 45,
		Parent = bb,
	})
	local scale = Theme.make("UIScale", { Scale = 0.2, Parent = bb })
	bb.Parent = head
	TweenService:Create(scale, TweenInfo.new(0.35, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	task.delay(3, function()
		if bb.Parent then
			local t = TweenService:Create(scale, TweenInfo.new(0.2), { Scale = 0 })
			t.Completed:Connect(function()
				bb:Destroy()
			end)
			t:Play()
		end
	end)
end

--------------------------------------------------------------------------------
-- Screen FX
--------------------------------------------------------------------------------
local function coinShower(count: number)
	local cam = workspace.CurrentCamera
	for i = 1, count do
		local isGem = i % 4 == 0
		local coin = Theme.label({
			Font = Theme.FontBold,
			Text = if isGem then "◆" else "●",
			TextColor3 = if isGem then C.Purple else C.Gold,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(math.random(), -0.1 - math.random() * 0.3),
			Size = UDim2.fromScale(0.05, 0.05),
			Rotation = math.random(0, 360),
			Parent = fxGui,
		})
		Theme.make("UIAspectRatioConstraint", { AspectRatio = 1, Parent = coin })
		Theme.make("UIStroke", { Color = Color3.fromRGB(120, 80, 0), Thickness = 2, Parent = coin })
		local fall = TweenService:Create(
			coin,
			TweenInfo.new(1.4 + math.random() * 1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{
				Position = UDim2.fromScale(coin.Position.X.Scale + (math.random() - 0.5) * 0.2, 1.15),
				Rotation = coin.Rotation + math.random(-360, 360),
			}
		)
		fall.Completed:Connect(function()
			coin:Destroy()
		end)
		fall:Play()
	end
	-- Camera shake
	if cam then
		task.spawn(function()
			for _ = 1, 10 do
				cam.CFrame *= CFrame.Angles(math.rad((math.random() - 0.5) * 1.2), math.rad((math.random() - 0.5) * 1.2), 0)
				RunService.RenderStepped:Wait()
			end
		end)
	end
end

local function banner(text: string, sub: string?)
	local frame = Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.5, 0.38),
		Size = UDim2.fromScale(0.8, 0.22),
		Parent = fxGui,
	})
	local title = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Gold,
		Size = UDim2.fromScale(1, 0.7),
		Text = text,
		Parent = frame,
	})
	Theme.make("UIStroke", { Color = C.Purple, Thickness = 4, Parent = title })
	Theme.gradient(Color3.fromRGB(255, 240, 150), C.Gold, 90).Parent = title
	if sub then
		Theme.label({
			Font = Theme.FontBold,
			TextColor3 = C.White,
			Position = UDim2.fromScale(0.1, 0.7),
			Size = UDim2.fromScale(0.8, 0.3),
			Text = sub,
			Parent = frame,
		})
	end
	local scale = Theme.make("UIScale", { Scale = 0.1, Parent = frame })
	TweenService:Create(scale, TweenInfo.new(0.5, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	task.delay(2.6, function()
		local t = TweenService:Create(scale, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0 })
		t.Completed:Connect(function()
			frame:Destroy()
		end)
		t:Play()
	end)
end

local function onBurst(kind: string, amount: number)
	if kind == "milestone" then
		local title = "RICH!"
		for _, m in Config.Rich.Milestones do
			if m.Amount == amount then
				title = m.Title
			end
		end
		banner(title .. "!", ("You've earned %s %s in total"):format(Config.Currency.Symbol, HudController.Abbreviate(amount)))
		coinShower(60)
		Theme.play("LevelUp")
	elseif kind == "rain" then
		banner("GLOW RAIN!", "Run to the plaza!")
		coinShower(40)
	elseif kind == "platinum" then
		banner("PLATINUM " .. tostring(amount) .. "!", "Your income is boosted forever")
		coinShower(80)
	end
end

-- "+123" floating above a collected coin.
local function coinPop(position: Vector3, value: number)
	local anchor = Instance.new("Part")
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.one * 0.1
	anchor.CFrame = CFrame.new(position)
	anchor.Parent = workspace
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromOffset(140, 50)
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.Parent = anchor
	local label = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Gold,
		Size = UDim2.fromScale(1, 1),
		Text = "+" .. HudController.Abbreviate(value),
		Parent = bb,
	})
	Theme.make("UIStroke", { Color = C.Void, Thickness = 2, Parent = label })
	TweenService:Create(bb, TweenInfo.new(0.9), { StudsOffset = Vector3.new(0, 4, 0) }):Play()
	local fade = TweenService:Create(label, TweenInfo.new(0.9), { TextTransparency = 1 })
	fade.Completed:Connect(function()
		anchor:Destroy()
	end)
	fade:Play()
	Theme.play("Click", 0.3)
end

--------------------------------------------------------------------------------
-- Overhead rich titles
--------------------------------------------------------------------------------
local function attachTitle(player: Player, char: Model)
	local head = char:WaitForChild("Head", 10)
	if not head then
		return
	end
	local bb = Instance.new("BillboardGui")
	bb.Name = "RichTitle"
	bb.Size = UDim2.fromOffset(220, 34)
	bb.StudsOffset = Vector3.new(0, 2.4, 0)
	bb.MaxDistance = 90
	bb.LightInfluence = 0
	local label = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Gold,
		Size = UDim2.fromScale(1, 1),
		Text = "",
		Parent = bb,
	})
	Theme.make("UIStroke", { Color = C.Purple, Thickness = 2, Parent = label })
	local function update()
		local title = player:GetAttribute("RichTitle")
		label.Text = if typeof(title) == "string" then ("♛ " .. title) else ""
		bb.Enabled = label.Text ~= ""
	end
	update()
	player:GetAttributeChangedSignal("RichTitle"):Connect(update)
	bb.Parent = head
end

local function trackPlayer(player: Player)
	player.CharacterAdded:Connect(function(char)
		attachTitle(player, char)
	end)
	if player.Character then
		task.spawn(attachTitle, player, player.Character)
	end
end

--------------------------------------------------------------------------------
-- Init
--------------------------------------------------------------------------------
function RichController.Init()
	fxGui = Theme.screenGui("RichFX", 10)
	fxGui.IgnoreGuiInset = true

	local shoutRemote = Remotes.Get("RichShout") :: RemoteEvent
	HudController.AddButton("I'M RICH!", C.Gold, 1, function()
		local now = os.clock()
		if now - lastShout < Config.Rich.ShoutCooldown then
			return
		end
		lastShout = now
		shoutRemote:FireServer()
		dive()
	end).TextColor3 = C.Void;

	(Remotes.Get("RichShoutBroadcast") :: RemoteEvent).OnClientEvent:Connect(function(player: Player, glow: number)
		showBubble(player, glow)
		if player == localPlayer then
			coinShower(25)
		end
	end);
	(Remotes.Get("RichBurst") :: RemoteEvent).OnClientEvent:Connect(onBurst);
	(Remotes.Get("CoinCollected") :: RemoteEvent).OnClientEvent:Connect(coinPop)

	-- Spin plaza coins locally (one loop for all coins).
	RunService.RenderStepped:Connect(function(dt)
		local spin = CFrame.Angles(0, dt * 3, 0)
		for _, coin in CollectionService:GetTagged("SpinningCoin") do
			if coin:IsA("BasePart") then
				coin.CFrame *= spin
			end
		end
	end)

	for _, p in Players:GetPlayers() do
		trackPlayer(p)
	end
	Players.PlayerAdded:Connect(trackPlayer)
end

return RichController
