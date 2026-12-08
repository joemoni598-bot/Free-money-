--!strict
-- LobbyService: builds the central lobby (ground, round plaza, paths to every base, elevator
-- placeholder, clover emblem, spawn) and sets the lighting mood.
--
-- Want to build your own lobby by hand? Put a Model named "Lobby" in Workspace. This service
-- will then leave the geometry alone and only set lighting.
-- The real elevator arrives in Phase 2. For now a closed "OUT OF ORDER" cab marks the spot.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local LobbyService = {}

local C = Config.Colors

local function part(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	local parent = props.Parent
	props.Parent = nil
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Parent = parent
	return p
end

-- A flat disc (cylinder lying on its side, so its round face is horizontal).
local function disc(radius: number, thickness: number, cf: CFrame, color: Color3, material: Enum.Material, parent: Instance): Part
	return part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(thickness, radius * 2, radius * 2),
		CFrame = cf * CFrame.Angles(0, 0, math.pi / 2),
		Color = color,
		Material = material,
		Parent = parent,
	})
end

-- Adds a SurfaceGui text sign to the given face of a part.
function LobbyService.Sign(target: BasePart, face: Enum.NormalId, text: string, color: Color3, font: Enum.Font?): TextLabel
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Sign"
	gui.Face = face
	gui.LightInfluence = 0
	gui.Brightness = 1.5
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = font or Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextColor3 = color
	label.Text = text
	label.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = C.Night
	stroke.Thickness = 3
	stroke.Parent = label
	gui.Parent = target
	return label
end

local function setupLighting()
	pcall(function()
		(Lighting :: any).Technology = Enum.Technology.Future
	end)
	Lighting.ClockTime = 17.6 -- golden hour: warm and a little mysterious
	Lighting.Brightness = 2.2
	Lighting.Ambient = Color3.fromRGB(70, 60, 80)
	Lighting.OutdoorAmbient = Color3.fromRGB(120, 110, 130)
	Lighting.EnvironmentDiffuseScale = 0.6
	Lighting.EnvironmentSpecularScale = 0.8
	if not Lighting:FindFirstChildOfClass("Atmosphere") then
		local atm = Instance.new("Atmosphere")
		atm.Density = 0.3
		atm.Haze = 1.2
		atm.Color = Color3.fromRGB(255, 220, 180)
		atm.Decay = Color3.fromRGB(110, 90, 140)
		atm.Glare = 0.3
		atm.Parent = Lighting
	end
	if not Lighting:FindFirstChildOfClass("BloomEffect") then
		local bloom = Instance.new("BloomEffect")
		bloom.Intensity = 0.4
		bloom.Size = 24
		bloom.Threshold = 1.6
		bloom.Parent = Lighting
	end
	if not Lighting:FindFirstChildOfClass("ColorCorrectionEffect") then
		local cc = Instance.new("ColorCorrectionEffect")
		cc.Saturation = 0.12
		cc.Contrast = 0.06
		cc.Parent = Lighting
	end
end

local function buildElevatorPlaceholder(parent: Instance)
	local model = Instance.new("Model")
	model.Name = "ElevatorPlaceholder"
	local size = Config.Lobby.ElevatorPlinthSize
	local plinth = part({
		Name = "Plinth",
		Size = size,
		CFrame = CFrame.new(0, size.Y / 2, 0),
		Color = C.Brass,
		Material = Enum.Material.Metal,
		Parent = model,
	})
	model.PrimaryPart = plinth
	-- Cab shell
	local cab = part({
		Name = "Cab",
		Size = Vector3.new(14, 18, 14),
		CFrame = CFrame.new(0, size.Y + 9, 0),
		Color = C.Velvet,
		Material = Enum.Material.Fabric,
		Parent = model,
	})
	-- Brass door frame on all four sides (the lobby elevator is visible from every base)
	for i = 0, 3 do
		local face = CFrame.Angles(0, i * math.pi / 2, 0)
		local frame = part({
			Name = "DoorFrame",
			Size = Vector3.new(9, 13, 0.6),
			CFrame = CFrame.new(0, size.Y + 6.5, 0) * face * CFrame.new(0, 0, -7.2),
			Color = C.Brass,
			Material = Enum.Material.Metal,
			Parent = model,
		})
		part({
			Name = "Doors",
			Size = Vector3.new(7.6, 11.8, 0.4),
			CFrame = frame.CFrame * CFrame.new(0, -0.2, -0.2),
			Color = Color3.fromRGB(60, 40, 30),
			Material = Enum.Material.Wood,
			Parent = model,
		})
		local dial = part({
			Name = "Dial",
			Size = Vector3.new(6, 3, 0.4),
			CFrame = CFrame.new(0, size.Y + 15.5, 0) * face * CFrame.new(0, 0, -7.2),
			Color = C.Night,
			Material = Enum.Material.SmoothPlastic,
			Parent = model,
		})
		LobbyService.Sign(dial, Enum.NormalId.Front, "▼ FLOOR ?", C.Clover)
	end
	local sign = part({
		Name = "OutOfOrder",
		Size = Vector3.new(10, 2.2, 0.3),
		CFrame = cab.CFrame * CFrame.new(0, -3, -7.6),
		Color = Color3.fromRGB(240, 220, 120),
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Parent = model,
	})
	LobbyService.Sign(sign, Enum.NormalId.Front, "OUT OF ORDER · OPENING SOON", C.Night)
	model.Parent = parent
end

local function buildLobby()
	local lobby = Instance.new("Model")
	lobby.Name = "Lobby"

	part({
		Name = "Ground",
		Size = Vector3.new(700, 2, 700),
		CFrame = CFrame.new(0, -1, 0),
		Color = Color3.fromRGB(70, 120, 60),
		Material = Enum.Material.Grass,
		Parent = lobby,
	})

	-- Round marble plaza with a brass ring
	disc(Config.Lobby.PlazaRadius + 1.5, 0.3, CFrame.new(0, 0.1, 0), C.Brass, Enum.Material.Metal, lobby).Name = "PlazaRing"
	disc(Config.Lobby.PlazaRadius, 0.4, CFrame.new(0, 0.15, 0), C.Marble, Enum.Material.Marble, lobby).Name = "Plaza"

	-- Clover emblem on the plaza floor, in front of each elevator face
	for i = 0, 3 do
		local a = i * math.pi / 2
		local center = CFrame.new(math.sin(a) * 22, 0.37, math.cos(a) * 22)
		for leaf = 0, 3 do
			local la = leaf * math.pi / 2 + math.pi / 4
			disc(2.2, 0.06, center * CFrame.new(math.cos(la) * 1.9, 0, math.sin(la) * 1.9), C.Clover, Enum.Material.Neon, lobby).Name =
				"Clover"
		end
	end

	-- Paths from the plaza to each base
	for i = 1, Config.Base.Count do
		local a = (i - 1) / Config.Base.Count * math.pi * 2
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		local startR = Config.Lobby.PlazaRadius - 2
		local endR = Config.Base.RingRadius - Config.Base.Size.Z / 2 + 1
		local mid = dir * (startR + endR) / 2
		part({
			Name = "Path",
			Size = Vector3.new(10, 0.3, endR - startR),
			CFrame = CFrame.lookAt(mid + Vector3.new(0, 0.12, 0), mid + dir + Vector3.new(0, 0.12, 0)),
			Color = Color3.fromRGB(200, 190, 170),
			Material = Enum.Material.Cobblestone,
			Parent = lobby,
		})
	end

	-- Lamp posts around the plaza
	for i = 1, 12 do
		local a = (i - 0.5) / 12 * math.pi * 2
		local pos = Vector3.new(math.cos(a), 0, math.sin(a)) * (Config.Lobby.PlazaRadius - 3)
		part({
			Name = "LampPost",
			Size = Vector3.new(0.6, 10, 0.6),
			CFrame = CFrame.new(pos + Vector3.new(0, 5, 0)),
			Color = C.Night,
			Material = Enum.Material.Metal,
			Parent = lobby,
		})
		local bulb = part({
			Name = "Lamp",
			Shape = Enum.PartType.Ball,
			Size = Vector3.one * 1.6,
			CFrame = CFrame.new(pos + Vector3.new(0, 10.6, 0)),
			Color = Color3.fromRGB(255, 220, 150),
			Material = Enum.Material.Neon,
			CanCollide = false,
			Parent = lobby,
		})
		local light = Instance.new("PointLight")
		light.Range = 18
		light.Brightness = 1.2
		light.Color = Color3.fromRGB(255, 210, 150)
		light.Parent = bulb
	end

	-- Fallback spawn on the plaza. BaseService moves each player to their own base.
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "LobbySpawn"
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Size = Vector3.new(8, 0.4, 8)
	spawn.CFrame = CFrame.new(0, 0.55, 30)
	spawn.Color = C.Clover
	spawn.Material = Enum.Material.SmoothPlastic
	spawn.Transparency = 0.4
	spawn.Duration = 0 -- no force field
	spawn.Parent = lobby

	-- Welcome sign
	local welcome = part({
		Name = "WelcomeSign",
		Size = Vector3.new(22, 6, 0.6),
		CFrame = CFrame.new(0, 26, 0),
		Color = C.Night,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Parent = lobby,
	})
	LobbyService.Sign(welcome, Enum.NormalId.Front, "ESCAPE THE FLOOR", C.Brass)
	LobbyService.Sign(welcome, Enum.NormalId.Back, "ESCAPE THE FLOOR", C.Brass)

	buildElevatorPlaceholder(lobby)
	lobby.Parent = workspace
end

function LobbyService.Init()
	setupLighting()
	if not workspace:FindFirstChild("Lobby") then
		buildLobby()
	end
	-- Remove Studio's default Baseplate if the place still has it.
	local baseplate = workspace:FindFirstChild("Baseplate")
	if baseplate and baseplate:IsA("BasePart") then
		baseplate:Destroy()
	end
end

return LobbyService
