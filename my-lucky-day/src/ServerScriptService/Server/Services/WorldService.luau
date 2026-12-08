--!strict
-- WorldService: lighting mood, plus a playable placeholder lounge when the place is empty.
--
-- Once your builders make the real lounge, tag cabinets "ReelRushCabinet" and boards
-- "LeaderboardBoard" (attribute Kind). This service then stops creating placeholders.
-- Casino imagery stays decorative. No playable casino tables, levers or wheels (COMPLIANCE.md).

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)

local WorldService = {}

local C = Config.Colors

local function part(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		(p :: any)[k] = v
	end
	return p
end

local function setupLighting()
	pcall(function()
		(Lighting :: any).Technology = Enum.Technology.Future
	end)
	Lighting.ClockTime = 0
	Lighting.Brightness = 1
	Lighting.Ambient = Color3.fromRGB(40, 25, 60)
	Lighting.OutdoorAmbient = Color3.fromRGB(30, 20, 50)
	Lighting.EnvironmentDiffuseScale = 0.4
	Lighting.EnvironmentSpecularScale = 1

	if not Lighting:FindFirstChildOfClass("BloomEffect") then
		local bloom = Instance.new("BloomEffect")
		bloom.Intensity = 0.6
		bloom.Size = 28
		bloom.Threshold = 1.4
		bloom.Parent = Lighting
	end
	if not Lighting:FindFirstChildOfClass("ColorCorrectionEffect") then
		local cc = Instance.new("ColorCorrectionEffect")
		cc.Saturation = 0.15
		cc.Contrast = 0.1
		cc.TintColor = Color3.fromRGB(245, 235, 255)
		cc.Parent = Lighting
	end
	if not Lighting:FindFirstChildOfClass("Atmosphere") then
		local atm = Instance.new("Atmosphere")
		atm.Density = 0.35
		atm.Color = Color3.fromRGB(80, 40, 120)
		atm.Decay = Color3.fromRGB(20, 10, 40)
		atm.Glare = 0.2
		atm.Haze = 1.5
		atm.Parent = Lighting
	end
end

-- Neon strips pulse between purple and blue with one looping tween each. These run on
-- the server and replicate, which is cheap because there are only a few strips.
local function pulse(p: BasePart, a: Color3, b: Color3, period: number)
	p.Color = a
	TweenService:Create(
		p,
		TweenInfo.new(period, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Color = b }
	):Play()
end

local function sign(parent: BasePart, text: string, color: Color3)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.LightInfluence = 0
	gui.Brightness = 2
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextColor3 = color
	label.Text = text
	local stroke = Instance.new("UIStroke")
	stroke.Color = C.Purple
	stroke.Thickness = 2
	stroke.Parent = label
	label.Parent = gui
	gui.Parent = parent
end

local function buildCabinet(parent: Instance, cf: CFrame, index: number)
	local model = Instance.new("Model")
	model.Name = "ReelRushCabinet_" .. index

	local base = part({
		Name = "Base",
		Size = Vector3.new(5, 7, 3),
		CFrame = cf * CFrame.new(0, 3.5, 0),
		Color = C.Void,
		Material = Enum.Material.SmoothPlastic,
		Reflectance = 0.15,
	})
	base.Parent = model
	model.PrimaryPart = base

	local screen = part({
		Name = "Screen",
		Size = Vector3.new(4, 2.6, 0.2),
		CFrame = cf * CFrame.new(0, 4.6, -1.55),
		Color = C.Panel,
		Material = Enum.Material.Glass,
		CanCollide = false,
	})
	screen.Parent = model
	sign(screen, "★ ◆ ☾", C.Gold)

	local marquee = part({
		Name = "Marquee",
		Size = Vector3.new(5, 1.2, 0.4),
		CFrame = cf * CFrame.new(0, 7.6, -1.3),
		Color = C.Void,
		Material = Enum.Material.SmoothPlastic,
	})
	marquee.Parent = model
	sign(marquee, "REEL RUSH", C.Gold)

	for _, x in { -2.6, 2.6 } do
		local trim = part({
			Name = "Trim",
			Size = Vector3.new(0.2, 7.4, 0.2),
			CFrame = cf * CFrame.new(x, 3.7, -1.5),
			Material = Enum.Material.Neon,
			CanCollide = false,
		})
		trim.Parent = model
		pulse(trim, C.Purple, C.Blue, 2 + index * 0.3)
	end

	model.Parent = parent
	CollectionService:AddTag(model, "ReelRushCabinet")
end

local function buildPlaceholderLounge()
	local folder = Instance.new("Folder")
	folder.Name = "PlaceholderLounge"

	local floor = part({
		Name = "Floor",
		Size = Vector3.new(120, 1, 120),
		CFrame = CFrame.new(0, -0.5, 0),
		Color = C.Void,
		Material = Enum.Material.SmoothPlastic,
		Reflectance = 0.15,
	})
	floor.Parent = folder

	for i = -2, 2 do
		local strip = part({
			Name = "NeonStrip",
			Size = Vector3.new(0.4, 0.05, 110),
			CFrame = CFrame.new(i * 20, 0.03, 0),
			Material = Enum.Material.Neon,
			CanCollide = false,
		})
		strip.Parent = folder
		pulse(strip, C.Purple, C.Blue, 3 + math.abs(i) * 0.5)
	end

	if not workspace:FindFirstChildWhichIsA("SpawnLocation", true) then
		local spawn = Instance.new("SpawnLocation")
		spawn.Anchored = true
		spawn.Size = Vector3.new(8, 1, 8)
		spawn.CFrame = CFrame.new(0, 0.5, 20)
		spawn.Color = C.Gold
		spawn.Material = Enum.Material.Neon
		spawn.Neutral = true
		spawn.Parent = folder
	end

	-- Arcade row of three cabinets facing the spawn (+Z).
	for i = 1, 3 do
		local cf = CFrame.new((i - 2) * 8, 0, -10) * CFrame.Angles(0, math.pi, 0)
		buildCabinet(folder, cf, i)
	end

	local welcome = part({
		Name = "WelcomeSign",
		Size = Vector3.new(30, 6, 0.5),
		CFrame = CFrame.new(0, 20, -28) * CFrame.Angles(0, math.pi, 0),
		Color = C.Void,
	})
	welcome.Parent = folder
	sign(welcome, Config.GameName, C.Gold)

	local weekly = part({
		Name = "WeeklyBoard",
		Size = Vector3.new(10, 12, 0.5),
		CFrame = CFrame.new(-22, 7, -6) * CFrame.Angles(0, math.rad(60) + math.pi, 0),
		Color = C.Void,
	})
	weekly:SetAttribute("Kind", "weekly")
	weekly.Parent = folder

	local allTime = part({
		Name = "AllTimeBoard",
		Size = Vector3.new(10, 12, 0.5),
		CFrame = CFrame.new(22, 7, -6) * CFrame.Angles(0, math.rad(-60) + math.pi, 0),
		Color = C.Void,
	})
	allTime:SetAttribute("Kind", "global")
	allTime.Parent = folder

	local richest = part({
		Name = "RichestBoard",
		Size = Vector3.new(12, 13, 0.5),
		CFrame = CFrame.new(0, 7.5, -28) * CFrame.Angles(0, math.pi, 0),
		Color = C.Void,
	})
	richest:SetAttribute("Kind", "rich")
	richest.Parent = folder

	folder.Parent = workspace
	CollectionService:AddTag(richest, "LeaderboardBoard")
	CollectionService:AddTag(weekly, "LeaderboardBoard")
	CollectionService:AddTag(allTime, "LeaderboardBoard")
end

function WorldService.Init()
	setupLighting()
	if #CollectionService:GetTagged("ReelRushCabinet") == 0 then
		buildPlaceholderLounge()
	end
end

return WorldService
