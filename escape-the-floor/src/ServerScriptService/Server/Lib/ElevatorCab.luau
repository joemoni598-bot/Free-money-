--!strict
-- ElevatorCab: builds one elevator cab and controls its doors, dial and interior checks.
-- Used for the lobby elevator and for the Exit Lift on every floor, so they look like the same
-- machine: a brass-and-velvet Art Deco cab with a green floor dial and a flickering EXIT sign.
--
-- Local space: the doors are on the cab's front face (-Z). Pass a CFrame whose LookVector
-- points the way the doors should face. The origin is the center of the cab floor's top surface.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)

local ElevatorCab = {}
ElevatorCab.__index = ElevatorCab

local C = Config.Colors
local E = Config.Elevator

export type Cab = typeof(setmetatable(
	{} :: {
		Model: Model,
		Origin: CFrame,
		LeftDoor: BasePart,
		RightDoor: BasePart,
		DialLabel: TextLabel,
		InfoLabel: TextLabel,
		DoorsOpen: boolean,
		_closed: { CFrame },
		_open: { CFrame },
	},
	ElevatorCab
))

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

local function surfaceText(target: BasePart, face: Enum.NormalId, text: string, color: Color3): TextLabel
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.LightInfluence = 0
	gui.Brightness = 2
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.Arcade
	label.TextScaled = true
	label.TextColor3 = color
	label.Text = text
	label.Parent = gui
	gui.Parent = target
	return label
end

-- Builds a cab at `origin` and parents it to `parent`.
function ElevatorCab.new(origin: CFrame, name: string, parent: Instance): Cab
	local size = E.InteriorSize
	local w, d, h = size.X, size.Z, size.Y
	local t = 1 -- wall thickness
	local halfW, halfD = w / 2, d / 2

	local model = Instance.new("Model")
	model.Name = name

	local floor = part({
		Name = "Floor",
		Size = Vector3.new(w + 2 * t, 1, d + 2 * t),
		CFrame = origin * CFrame.new(0, -0.5, 0),
		Color = Color3.fromRGB(70, 45, 30),
		Material = Enum.Material.WoodPlanks,
		Parent = model,
	})
	model.PrimaryPart = floor

	-- Velvet walls and ceiling
	local function wall(sz: Vector3, offset: Vector3, nm: string)
		part({
			Name = nm,
			Size = sz,
			CFrame = origin * CFrame.new(offset),
			Color = C.Velvet,
			Material = Enum.Material.Fabric,
			Parent = model,
		})
	end
	wall(Vector3.new(w + 2 * t, h, t), Vector3.new(0, h / 2, halfD + t / 2), "BackWall")
	wall(Vector3.new(t, h, d), Vector3.new(-halfW - t / 2, h / 2, 0), "LeftWall")
	wall(Vector3.new(t, h, d), Vector3.new(halfW + t / 2, h / 2, 0), "RightWall")
	wall(Vector3.new(w + 2 * t, t, d + 2 * t), Vector3.new(0, h + t / 2, 0), "Ceiling")

	-- Front wall with the doorway
	local sideW = (w + 2 * t - E.DoorWidth) / 2
	for _, sign in { -1, 1 } do
		part({
			Name = "FrontWall",
			Size = Vector3.new(sideW, h, t),
			CFrame = origin * CFrame.new(sign * (E.DoorWidth / 2 + sideW / 2), h / 2, -halfD - t / 2),
			Color = C.Brass,
			Material = Enum.Material.Metal,
			Parent = model,
		})
	end
	part({
		Name = "Header",
		Size = Vector3.new(E.DoorWidth, h - E.DoorHeight, t),
		CFrame = origin * CFrame.new(0, E.DoorHeight + (h - E.DoorHeight) / 2, -halfD - t / 2),
		Color = C.Brass,
		Material = Enum.Material.Metal,
		Parent = model,
	})

	-- Sliding doors: closed in the doorway, open tucked behind the front wall pieces.
	local doorW = E.DoorWidth / 2
	local doorZ = -halfD - t - 0.3
	local closed = {
		origin * CFrame.new(-doorW / 2, E.DoorHeight / 2, doorZ),
		origin * CFrame.new(doorW / 2, E.DoorHeight / 2, doorZ),
	}
	local opened = {
		origin * CFrame.new(-doorW / 2 - doorW + 0.2, E.DoorHeight / 2, doorZ),
		origin * CFrame.new(doorW / 2 + doorW - 0.2, E.DoorHeight / 2, doorZ),
	}
	local doors = {}
	for i = 1, 2 do
		doors[i] = part({
			Name = if i == 1 then "LeftDoor" else "RightDoor",
			Size = Vector3.new(doorW, E.DoorHeight, 0.4),
			CFrame = closed[i],
			Color = Color3.fromRGB(200, 160, 70),
			Material = Enum.Material.Metal,
			Reflectance = 0.2,
			Parent = model,
		})
	end

	-- Dial above the door (outside) and an info panel inside on the back wall.
	local dial = part({
		Name = "Dial",
		Size = Vector3.new(8, 2.6, 0.4),
		CFrame = origin * CFrame.new(0, h - 1.4, -halfD - t - 0.25),
		Color = C.Night,
		Material = Enum.Material.SmoothPlastic,
		Parent = model,
	})
	local dialLabel = surfaceText(dial, Enum.NormalId.Front, "▼ FLOOR ?", C.Clover)

	local exitSign = part({
		Name = "ExitSign",
		Size = Vector3.new(4, 1.2, 0.3),
		CFrame = origin * CFrame.new(0, h + 1.4, -halfD - t - 0.2),
		Color = Color3.fromRGB(30, 10, 10),
		Material = Enum.Material.SmoothPlastic,
		Parent = model,
	})
	surfaceText(exitSign, Enum.NormalId.Front, "EXIT", Color3.fromRGB(255, 70, 50))
	CollectionService:AddTag(exitSign, "ExitSign") -- clients make it flicker

	local panel = part({
		Name = "InfoPanel",
		Size = Vector3.new(6, 2.4, 0.2),
		CFrame = origin * CFrame.new(0, 9, halfD - 0.15), -- Front (-Z) faces into the cab
		Color = C.Night,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Parent = model,
	})
	local infoLabel = surfaceText(panel, Enum.NormalId.Front, "", C.Brass)

	-- Brass handrail on three walls and a warm ceiling light
	for _, spec in {
		{ Vector3.new(w - 1, 0.3, 0.3), Vector3.new(0, 3.5, halfD - 0.5) },
		{ Vector3.new(0.3, 0.3, d - 1), Vector3.new(-halfW + 0.5, 3.5, 0) },
		{ Vector3.new(0.3, 0.3, d - 1), Vector3.new(halfW - 0.5, 3.5, 0) },
	} do
		part({
			Name = "Handrail",
			Size = spec[1],
			CFrame = origin * CFrame.new(spec[2]),
			Color = C.Brass,
			Material = Enum.Material.Metal,
			CanCollide = false,
			Parent = model,
		})
	end
	local lamp = part({
		Name = "CeilingLamp",
		Size = Vector3.new(4, 0.3, 4),
		CFrame = origin * CFrame.new(0, h - 0.2, 0),
		Color = Color3.fromRGB(255, 225, 170),
		Material = Enum.Material.Neon,
		CanCollide = false,
		Parent = model,
	})
	local light = Instance.new("PointLight")
	light.Name = "CabLight"
	light.Range = 16
	light.Brightness = 1.6
	light.Color = Color3.fromRGB(255, 215, 160)
	light.Parent = lamp
	CollectionService:AddTag(lamp, "CabLamp") -- clients flicker it during rides

	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	model.Parent = parent

	local self = setmetatable({
		Model = model,
		Origin = origin,
		LeftDoor = doors[1],
		RightDoor = doors[2],
		DialLabel = dialLabel,
		InfoLabel = infoLabel,
		DoorsOpen = false,
		_closed = closed,
		_open = opened,
	}, ElevatorCab)
	return self
end

-- Slides the doors. Returns once the tween has finished (unless instant).
function ElevatorCab.SetDoors(self: Cab, open: boolean, instant: boolean?)
	self.DoorsOpen = open
	local targets = if open then self._open else self._closed
	if instant then
		self.LeftDoor.CFrame = targets[1]
		self.RightDoor.CFrame = targets[2]
		return
	end
	local info = TweenInfo.new(E.DoorTime, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
	local tween = TweenService:Create(self.LeftDoor, info, { CFrame = targets[1] })
	TweenService:Create(self.RightDoor, info, { CFrame = targets[2] }):Play()
	tween:Play()
	tween.Completed:Wait()
end

function ElevatorCab.SetDial(self: Cab, text: string, color: Color3?)
	self.DialLabel.Text = text
	self.DialLabel.TextColor3 = color or C.Clover
end

function ElevatorCab.SetInfo(self: Cab, text: string)
	self.InfoLabel.Text = text
end

-- True if a world position is inside the cab's interior.
function ElevatorCab.IsInside(self: Cab, position: Vector3): boolean
	local size = E.InteriorSize
	local rel = self.Origin:PointToObjectSpace(position)
	return math.abs(rel.X) <= size.X / 2 and math.abs(rel.Z) <= size.Z / 2 and rel.Y >= -1 and rel.Y <= size.Y
end

-- Where to put a rider so they keep their spot when moved between two cabs.
function ElevatorCab.Transfer(from: Cab, to: Cab, rootCFrame: CFrame): CFrame
	return to.Origin * from.Origin:ToObjectSpace(rootCFrame)
end

-- A spot inside the cab for placing players (spread out in a ring so nobody overlaps).
function ElevatorCab.SpotFor(self: Cab, index: number): CFrame
	local a = (index - 1) / 8 * math.pi * 2
	return self.Origin * CFrame.new(math.cos(a) * 3.5, 3, math.sin(a) * 3.5 + 1)
end

-- Position just outside the doors, facing away from the cab.
function ElevatorCab.OutsideSpot(self: Cab): CFrame
	return self.Origin * CFrame.new(0, 3, -E.InteriorSize.Z / 2 - 6)
end

function ElevatorCab.Destroy(self: Cab)
	self.Model:Destroy()
end

return ElevatorCab
