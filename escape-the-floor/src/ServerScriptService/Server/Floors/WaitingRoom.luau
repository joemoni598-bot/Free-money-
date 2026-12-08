--!strict
-- Floor: THE WAITING ROOM (tutorial)
-- Picked for any party with someone who has never escaped a floor. A calm room with one pit
-- and stepping stones that teaches the basic rule: reach the EXIT LIFT before the floor collapses.
-- Layout (local space): the arrival cab at +Z, the Exit Lift at -Z.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Build = require(script.Parent.Parent.Lib.Build)

local Floor = {}

Floor.Name = "THE WAITING ROOM"
Floor.Hint = "Cross the gap and reach the EXIT LIFT before the floor collapses!"
Floor.Warning = nil :: string?

local C = Config.Colors

function Floor.Build(origin: CFrame, _ctx: any)
	local model = Instance.new("Model")
	model.Name = "Floor_WaitingRoom"
	local carpet = Color3.fromRGB(90, 30, 45)

	Build.Part({
		Name = "FrontFloor",
		Size = Vector3.new(40, 1, 72),
		CFrame = origin * CFrame.new(0, -0.5, 31),
		Color = carpet,
		Material = Enum.Material.Carpet,
		Parent = model,
	})
	Build.Part({
		Name = "BackFloor",
		Size = Vector3.new(40, 1, 42),
		CFrame = origin * CFrame.new(0, -0.5, -46),
		Color = carpet,
		Material = Enum.Material.Carpet,
		Parent = model,
	})
	for i, spec in { { -4, -8.5 }, { 4, -15 }, { -3, -21.5 } } do
		Build.Part({
			Name = "Stone_" .. i,
			Size = Vector3.new(6, 1, 5),
			CFrame = origin * CFrame.new(spec[1], -0.5, spec[2]),
			Color = C.Brass,
			Material = Enum.Material.Metal,
			Parent = model,
		})
	end
	for _, x in { -20.5, 20.5 } do
		Build.Part({
			Name = "Wall",
			Size = Vector3.new(1, 24, 134),
			CFrame = origin * CFrame.new(x, 12, 0),
			Color = Color3.fromRGB(40, 30, 45),
			Material = Enum.Material.Plaster,
			Parent = model,
		})
		local strip = Build.Part({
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
	local sign = Build.Part({
		Name = "ExitArrow",
		Size = Vector3.new(16, 3, 0.4),
		CFrame = origin * CFrame.new(0, 16, 20),
		Color = C.Night,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Parent = model,
	})
	Build.Sign(sign, Enum.NormalId.Back, "EXIT LIFT ▲", Color3.fromRGB(255, 80, 60)) -- Back faces the arrival cab

	-- Egg spots (floor surface, local space). The hidden one is tucked behind the arrival cab.
	local eggSpots = {}
	for _, v in {
		Vector3.new(-12, 0, 40), Vector3.new(12, 0, 34), Vector3.new(-10, 0, 8), Vector3.new(9, 0, 2),
		Vector3.new(4, 0, -15), Vector3.new(-12, 0, -34), Vector3.new(12, 0, -40), Vector3.new(0, 0, -30),
	} do
		table.insert(eggSpots, { Position = (origin * CFrame.new(v)).Position })
	end
	table.insert(eggSpots, { Position = (origin * CFrame.new(17, 0, 64)).Position, Hidden = true })

	return {
		Model = model,
		EggSpots = eggSpots,
		ArrivalOrigin = origin * CFrame.new(0, 0, 58),
		ExitOrigin = origin * CFrame.new(0, 0, -58) * CFrame.Angles(0, math.pi, 0),
		Duration = 60,
	}
end

return Floor
