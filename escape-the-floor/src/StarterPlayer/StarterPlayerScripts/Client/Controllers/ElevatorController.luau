--!strict
-- ElevatorController: everything you see and feel around the elevator.
--   * Boarding panel while you're inside the lobby elevator ("DEPARTS IN 12 · 3/8 RIDERS").
--   * Ride: camera shake, flickering cab lights, a dimmed screen with a spinning floor counter.
--   * Arrival: a floor reveal card (number + name + hint) and a red warning screen for danger floors.
--   * Collapse timer in the top dial while you're on a floor.
--   * ESCAPED! and FAILED result cards.
--   * Every EXIT sign flickers (local only, so it costs the server nothing).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Format)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Theme = require(script.Parent.Parent.UI.Theme)
local HudController = require(script.Parent.HudController)

local ElevatorController = {}

local C = Theme.Colors
local localPlayer = Players.LocalPlayer

local gui: ScreenGui
local boardPanel: Frame
local boardLabel: TextLabel
local dimmer: Frame
local rideLabel: TextLabel
local elevatorState: { [string]: any }? = nil
local floorEndsAt: number? = nil
local floorName = ""
local floorDepth = 1
local liftLeavesAt: number? = nil
local shaking = false
local choicePanel: Frame
local choiceTitle: TextLabel
local choiceTimer: TextLabel
local deeperButton: TextButton
local homeButton: TextButton
local choiceLeavesAt: number? = nil
local savedLighting: { [string]: any }? = nil
local flashlight: SpotLight? = nil

--------------------------------------------------------------------------------
-- UI building
--------------------------------------------------------------------------------
local function build()
	gui = Theme.screenGui("ElevatorUI", 4)
	gui.IgnoreGuiInset = true

	dimmer = Theme.make("Frame", {
		Name = "Dimmer",
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = gui,
	})
	rideLabel = Theme.label({
		Font = Enum.Font.Arcade,
		TextColor3 = C.Clover,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromScale(0.5, 0.15),
		Text = "",
		TextTransparency = 1,
		Parent = gui,
	})

	boardPanel = Theme.panel({
		Name = "BoardPanel",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.11),
		Size = UDim2.fromScale(0.34, 0.08),
		Visible = false,
		Parent = gui,
	})
	Theme.make("UISizeConstraint", { MinSize = Vector2.new(240, 44), MaxSize = Vector2.new(520, 72), Parent = boardPanel })
	boardLabel = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Brass,
		Position = UDim2.fromScale(0.04, 0.12),
		Size = UDim2.fromScale(0.92, 0.76),
		Text = "",
		Parent = boardPanel,
	})

	-- Go Deeper / Go Home choice (bottom-center, above the action bar)
	choicePanel = Theme.panel({
		Name = "ChoicePanel",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 0.86),
		Size = UDim2.fromScale(0.46, 0.24),
		Visible = false,
		Parent = gui,
	})
	Theme.make("UISizeConstraint", { MinSize = Vector2.new(300, 150), MaxSize = Vector2.new(640, 240), Parent = choicePanel })
	choiceTitle = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Brass,
		Position = UDim2.fromScale(0.05, 0.06),
		Size = UDim2.fromScale(0.9, 0.26),
		Text = "",
		Parent = choicePanel,
	})
	choiceTimer = Theme.label({
		TextColor3 = C.White,
		Position = UDim2.fromScale(0.05, 0.32),
		Size = UDim2.fromScale(0.9, 0.16),
		Text = "",
		Parent = choicePanel,
	})
	local choiceRemote = Remotes.Get("RunChoice") :: RemoteEvent
	deeperButton = Theme.button({
		Name = "Deeper",
		Text = "GO DEEPER",
		Accent = C.Danger,
		Position = UDim2.fromScale(0.05, 0.55),
		Size = UDim2.fromScale(0.42, 0.36),
		Parent = choicePanel,
	}, function()
		choiceRemote:FireServer("deeper")
	end)
	homeButton = Theme.button({
		Name = "Home",
		Text = "GO HOME",
		Accent = C.CloverDark,
		Position = UDim2.fromScale(0.53, 0.55),
		Size = UDim2.fromScale(0.42, 0.36),
		Parent = choicePanel,
	}, function()
		choiceRemote:FireServer("home")
		choicePanel.Visible = false
	end)
	Theme.textMax(30).Parent = deeperButton
	Theme.textMax(30).Parent = homeButton
end

--------------------------------------------------------------------------------
-- Lights Out modifier (client-only darkness plus a flashlight on your head)
--------------------------------------------------------------------------------
local Lighting = game:GetService("Lighting")
local function setLightsOut(on: boolean)
	if on and not savedLighting then
		savedLighting = {
			Brightness = Lighting.Brightness,
			ClockTime = Lighting.ClockTime,
			Ambient = Lighting.Ambient,
			OutdoorAmbient = Lighting.OutdoorAmbient,
			ExposureCompensation = Lighting.ExposureCompensation,
		}
		Lighting.Brightness = 0
		Lighting.ClockTime = 0
		Lighting.Ambient = Color3.fromRGB(6, 6, 12)
		Lighting.OutdoorAmbient = Color3.fromRGB(6, 6, 12)
		Lighting.ExposureCompensation = -1
		local head = localPlayer.Character and localPlayer.Character:FindFirstChild("Head")
		if head then
			local spot = Instance.new("SpotLight")
			spot.Name = "Flashlight"
			spot.Range = 45
			spot.Angle = 55
			spot.Brightness = 4
			spot.Face = Enum.NormalId.Front
			spot.Shadows = true
			spot.Parent = head
			flashlight = spot
		end
	elseif not on and savedLighting then
		for k, v in savedLighting :: { [string]: any } do
			(Lighting :: any)[k] = v
		end
		savedLighting = nil
		if flashlight then
			flashlight:Destroy()
			flashlight = nil
		end
	end
end

-- A big centered card that pops in and fades out.
local function card(title: string, subtitle: string?, color: Color3, seconds: number, small: string?)
	local frame = Theme.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.5, 0.36),
		Size = UDim2.fromScale(0.8, 0.26),
		Parent = gui,
	})
	local labels = {}
	if small then
		local l = Theme.label({
			Font = Enum.Font.Arcade,
			TextColor3 = C.White,
			Position = UDim2.fromScale(0.3, 0),
			Size = UDim2.fromScale(0.4, 0.2),
			Text = small,
			Parent = frame,
		})
		table.insert(labels, l)
	end
	local t = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = color,
		Position = UDim2.fromScale(0, 0.2),
		Size = UDim2.fromScale(1, 0.5),
		Text = title,
		Parent = frame,
	})
	Theme.make("UIStroke", { Color = C.Night, Thickness = 4, Parent = t })
	table.insert(labels, t)
	if subtitle then
		local s = Theme.label({
			Font = Theme.FontMedium,
			TextColor3 = C.White,
			Position = UDim2.fromScale(0.08, 0.72),
			Size = UDim2.fromScale(0.84, 0.24),
			Text = subtitle,
			Parent = frame,
		})
		Theme.make("UIStroke", { Color = C.Night, Thickness = 2, Parent = s })
		table.insert(labels, s)
	end
	local scale = Theme.make("UIScale", { Scale = 0.3, Parent = frame })
	TweenService:Create(scale, TweenInfo.new(0.45, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	task.delay(seconds, function()
		for _, l in labels do
			TweenService:Create(l, TweenInfo.new(0.4), { TextTransparency = 1 }):Play()
			local stroke = l:FindFirstChildOfClass("UIStroke")
			if stroke then
				TweenService:Create(stroke, TweenInfo.new(0.4), { Transparency = 1 }):Play()
			end
		end
		task.wait(0.45)
		frame:Destroy()
	end)
end

--------------------------------------------------------------------------------
-- Ride effects
--------------------------------------------------------------------------------
local function flickerCabLights(seconds: number)
	local lamps = CollectionService:GetTagged("CabLamp")
	local deadline = os.clock() + seconds
	task.spawn(function()
		while os.clock() < deadline do
			for _, lamp in lamps do
				local light = lamp:FindFirstChildOfClass("PointLight")
				if light then
					light.Enabled = math.random() > 0.3
				end
			end
			task.wait(0.05 + math.random() * 0.15)
		end
		for _, lamp in lamps do
			local light = lamp:FindFirstChildOfClass("PointLight")
			if light then
				light.Enabled = true
			end
		end
	end)
end

local function shakeCamera(seconds: number, strength: number)
	shaking = true
	local deadline = os.clock() + seconds
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		local cam = workspace.CurrentCamera
		if os.clock() > deadline or not shaking then
			conn:Disconnect()
			shaking = false
			return
		end
		if cam then
			local s = strength * (0.5 + math.random() * 0.5)
			cam.CFrame *= CFrame.Angles(math.rad((math.random() - 0.5) * s), math.rad((math.random() - 0.5) * s), 0)
		end
	end)
end

local function playRide(duration: number)
	boardPanel.Visible = false
	TweenService:Create(dimmer, TweenInfo.new(0.6), { BackgroundTransparency = 0.35 }):Play()
	rideLabel.TextTransparency = 0
	flickerCabLights(duration)
	shakeCamera(duration, 0.8)
	Theme.play("Click", 0.2)
	-- The floor counter spins through random numbers, then slows down.
	task.spawn(function()
		local start = os.clock()
		while os.clock() - start < duration - 0.6 do
			rideLabel.Text = ("FLOOR %02d"):format(math.random(1, 99))
			local t = (os.clock() - start) / duration
			task.wait(0.04 + t * 0.2)
		end
		rideLabel.Text = "FLOOR ??"
	end)
	task.delay(duration, function()
		TweenService:Create(dimmer, TweenInfo.new(0.5), { BackgroundTransparency = 1 }):Play()
		TweenService:Create(rideLabel, TweenInfo.new(0.5), { TextTransparency = 1 }):Play()
	end)
end

local function warningFlash(text: string)
	local tint = Theme.make("Frame", {
		BackgroundColor3 = C.Danger,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = gui,
	})
	card("⚠ DANGER ⚠", text, C.Danger, 3)
	task.spawn(function()
		for _ = 1, 6 do
			tint.BackgroundTransparency = 0.7
			task.wait(0.25)
			tint.BackgroundTransparency = 1
			task.wait(0.25)
		end
		tint:Destroy()
	end)
end

--------------------------------------------------------------------------------
-- Events
--------------------------------------------------------------------------------
local function onElevatorState(payload: { [string]: any })
	elevatorState = payload
end

local function leaveFloorUI()
	floorEndsAt = nil
	liftLeavesAt = nil
	choiceLeavesAt = nil
	choicePanel.Visible = false
	HudController.SetDepth(nil)
end

local function onRunEvent(kind: string, data: { [string]: any })
	if kind == "depart" then
		leaveFloorUI()
		setLightsOut(false)
		playRide(data.Duration or Config.Elevator.RideTime)
	elseif kind == "arrive" then
		floorName = data.Name
		floorDepth = data.Depth
		floorEndsAt = data.EndsAt
		liftLeavesAt = nil
		card(data.Name, data.Hint, C.Brass, 3.5, ("FLOOR %d"):format(data.Depth))
		if data.Modifier == "LightsOut" then
			task.delay(1, setLightsOut, true)
		end
		if data.Warning then
			task.delay(1.2, warningFlash, data.Warning)
		end
	elseif kind == "liftleaving" then
		liftLeavesAt = data.LeavesAt
		HudController.Toast(("⚡ %s escaped! The Exit Lift leaves soon!"):format(data.By or "Someone"), "warning")
	elseif kind == "escaped" then
		floorEndsAt = nil
		HudController.SetDepth(nil)
		card(
			"ESCAPED!",
			("+%s%s%s"):format(
				Config.Currency.Symbol,
				Format.Commas(data.Reward or 0),
				if data.Place == 1 then "  ·  FIRST OUT!" else ""
			),
			C.Good,
			2.4
		)
		Theme.play("LevelUp")
		choiceLeavesAt = data.LeavesAt
		choiceTitle.Text = ("GO DEEPER TO FLOOR %d?"):format(data.NextDepth or (floorDepth + 1))
		deeperButton.Visible = true
		homeButton.Visible = true
		choicePanel.Visible = true
	elseif kind == "waiting" then
		choiceLeavesAt = data.LeavesAt
		choiceTitle.Text = ("GOING DEEPER · FLOOR %d"):format(data.NextDepth or (floorDepth + 1))
		deeperButton.Visible = false
		homeButton.Visible = false
	elseif kind == "result" then
		leaveFloorUI()
		setLightsOut(false)
		if not data.Escaped then
			card("YOU DIDN'T ESCAPE", data.Reason, C.Bad, 3)
		elseif data.WentHome then
			card("SAFE!", ("You escaped floor %d. Back to the lobby."):format(data.Depth or 1), C.Good, 2.5)
		end
	end
end

local function update()
	-- Collapse timer in the top dial
	local now = workspace:GetServerTimeNow()
	if floorEndsAt then
		local collapseLeft = (floorEndsAt :: number) - now
		if liftLeavesAt and (liftLeavesAt :: number) < (floorEndsAt :: number) then
			local liftLeft = (liftLeavesAt :: number) - now
			HudController.SetDepth(("FLOOR %d · LIFT LEAVES IN %s"):format(floorDepth, Format.Duration(math.max(0, liftLeft))))
		else
			HudController.SetDepth(
				("FLOOR %d · %s · %s"):format(floorDepth, floorName, Format.Duration(math.max(0, collapseLeft)))
			)
		end
	end
	if choicePanel.Visible and choiceLeavesAt then
		local left = math.max(0, (choiceLeavesAt :: number) - now)
		choiceTimer.Text = if (choiceLeavesAt :: number) < math.huge
			then ("The lift leaves in %s. Stay inside to go deeper."):format(Format.Duration(left))
			else "Waiting for the others… stay inside to go deeper."
	end

	-- Boarding panel
	local st = elevatorState
	local riding = st ~= nil and table.find(st.Riders, localPlayer.UserId) ~= nil
	if st and riding and (st.State == "Countdown" or st.State == "Closing") then
		boardPanel.Visible = true
		if st.State == "Closing" then
			boardLabel.Text = "DOORS CLOSING…"
		else
			local left = math.max(0, math.ceil(st.DepartAt - workspace:GetServerTimeNow()))
			boardLabel.Text = ("DEPARTS IN %d  ·  %d/%d RIDERS"):format(left, #st.Riders, st.Capacity)
		end
	else
		boardPanel.Visible = false
	end
end

local function flickerExitSigns()
	while true do
		task.wait(0.12)
		for _, sign in CollectionService:GetTagged("ExitSign") do
			local label = sign:FindFirstChildWhichIsA("SurfaceGui")
			local text = label and label:FindFirstChildOfClass("TextLabel")
			if text then
				text.TextTransparency = if math.random() < 0.08 then 0.85 else 0
			end
		end
	end
end

function ElevatorController.Init()
	build();
	(Remotes.Get("ElevatorState") :: RemoteEvent).OnClientEvent:Connect(onElevatorState);
	(Remotes.Get("RunEvent") :: RemoteEvent).OnClientEvent:Connect(onRunEvent)
	RunService.RenderStepped:Connect(update)
	task.spawn(flickerExitSigns)
end

return ElevatorController
