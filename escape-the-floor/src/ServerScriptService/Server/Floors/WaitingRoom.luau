--!strict
-- Floor: THE WAITING ROOM (placeholder, depth 1)
--
-- The simplest possible floor. It exists so the elevator → floor → escape loop can be tested in Phase 2.
-- Every floor module follows this interface (Phase 3 adds many more):
--
--   Floor.Name      string
--   Floor.Hint      string, shown under the name when the doors open
--   Floor.Warning   string?, shown on a red warning screen for dangerous floors
--   Floor.Duration  seconds before the floor "collapses"
--   Floor.Build(origin: CFrame, depth: number) -> {
--       Model: Model,           everything the floor built (destroyed on cleanup)
--       ArrivalOrigin: CFrame,  where the arrival cab goes (doors face into the floor)
--       ExitOrigin: CFrame,     where the Exit Lift goes
--       Tick: ((dt) -> ())?,    optional per-step hazard logic
--   }
--
-- Layout (local space): the arrival cab at +Z, the Exit Lift at -Z, and a pit with stepping stones between them.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local Floor = {}

Floor.Name = "THE WAITING ROOM"
Floor.Hint = "Cross the gap and reach the EXIT LIFT before the floor collapses!"
Floor.Warning = nil :: string?
Floor.Duration = 60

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

function Floor.Build(origin: CFrame, _depth: number)
	local model = Instance.new("Model")
	model.Name = "Floor_WaitingRoom"

	local carpet = Color3.fromRGB(90, 30, 45)
	-- Front section: from the arrival cab to the edge of the pit
	part({
		Name = "FrontFloor",
		Size = Vector3.new(40, 1, 72),
		CFrame = origin * CFrame.new(0, -0.5, 31),
		Color = carpet,
		Material = Enum.Material.Carpet,
		Parent = model,
	})
	-- Back section: from the far side of the pit to the Exit Lift
	part({
		Name = "BackFloor",
		Size = Vector3.new(40, 1, 42),
		CFrame = origin * CFrame.new(0, -0.5, -46),
		Color = carpet,
		Material = Enum.Material.Carpet,
		Parent = model,
	})
	-- Stepping stones over the pit (falling in counts as failing)
	for i, spec in { { -4, -8.5 }, { 4, -15 }, { -3, -21.5 } } do
		part({
			Name = "Stone_" .. i,
			Size = Vector3.new(6, 1, 5),
			CFrame = origin * CFrame.new(spec[1], -0.5, spec[2]),
			Color = C.Brass,
			Material = Enum.Material.Metal,
			Parent = model,
		})
	end
	-- Side walls, plus green neon strips so the room reads in the dark
	for _, x in { -20.5, 20.5 } do
		part({
			Name = "Wall",
			Size = Vector3.new(1, 24, 134),
			CFrame = origin * CFrame.new(x, 12, 0),
			Color = Color3.fromRGB(40, 30, 45),
			Material = Enum.Material.Plaster,
			Parent = model,
		})
		local strip = part({
			Name = "Strip",
			Size = Vector3.new(0.3, 0.4, 134),
			CFrame = origin * CFrame.new(x * 0.97, 6, 0),
			Color = C.Clover,
			Material = Enum.Material.Neon,
			CanCollide = false,
			Parent = model,
		})
		local light = Instance.new("SurfaceLight")
		light.Face = if x < 0 then Enum.NormalId.Right else Enum.NormalId.Left
		light.Range = 14
		light.Brightness = 1.2
		light.Color = C.Clover
		light.Parent = strip
	end
	-- Hanging sign pointing at the exit
	local sign = part({
		Name = "ExitArrow",
		Size = Vector3.new(16, 3, 0.4),
		CFrame = origin * CFrame.new(0, 16, 20),
		Color = C.Night,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Parent = model,
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Back -- faces the arrival cab (+Z)
	gui.LightInfluence = 0
	gui.Brightness = 2
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.Arcade
	label.TextScaled = true
	label.TextColor3 = Color3.fromRGB(255, 80, 60)
	label.Text = "EXIT LIFT ▲"
	label.Parent = gui
	gui.Parent = sign

	return {
		Model = model,
		-- Arrival cab at +Z with its doors facing -Z (into the room)
		ArrivalOrigin = origin * CFrame.new(0, 0, 58),
		-- Exit Lift at -Z with its doors facing +Z (toward the players)
		ExitOrigin = origin * CFrame.new(0, 0, -58) * CFrame.Angles(0, math.pi, 0),
		Tick = nil,
	}
end

return Floor
