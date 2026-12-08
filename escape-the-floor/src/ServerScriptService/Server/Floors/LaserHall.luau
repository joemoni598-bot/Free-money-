--!strict
-- Floor: THE LASER CORRIDOR (obstacle: lasers)
-- A long corridor split into sections, each with a moving laser:
--   SWEEPER  a vertical laser wall sliding side to side (wait for the gap and run past)
--   HURDLE   a low laser bar sliding back and forth along the floor (jump over it)
-- From band 3, sweeper sections get a second, out-of-phase beam.
-- Lasers move every frame on the server, and hits are checked against the server's own laser
-- positions. Each hitbox is thinner than the glowing beam, so near misses feel fair.

local RunService = game:GetService("RunService")

local Build = require(script.Parent.Parent.Lib.Build)

local Floor = {}

Floor.Name = "THE LASER CORRIDOR"
Floor.Hint = "Time your run past the sweepers and JUMP the low beams!"
Floor.Warning = "Lasers ahead. One touch and you're out!" :: string?

local RED = Color3.fromRGB(255, 40, 60)
local HALF_W = 14 -- corridor half-width

type Laser = {
	Visual: Part,
	Hitbox: Part,
	Kind: "Sweeper" | "Hurdle",
	Center: number, -- section center (local z)
	Phase: number,
}

function Floor.Build(origin: CFrame, ctx: any)
	local band: number = ctx.Band
	local rng: Random = ctx.Rng
	local model = Instance.new("Model")
	model.Name = "Floor_LaserHall"

	local sections = 4 + band
	local sectionLength = 20
	local speed = 1.1 + band * 0.35 -- radians per second
	local length = 10 + sections * sectionLength
	local duration = 40 + sections * 6

	-- Corridor: floor from the arrival cab (+Z) to the Exit Lift (-Z)
	local floorFront, floorBack = 26, -length - 26
	Build.Part({
		Name = "Floor",
		Size = Vector3.new(HALF_W * 2, 1, floorFront - floorBack),
		CFrame = origin * CFrame.new(0, -0.5, (floorFront + floorBack) / 2),
		Color = Color3.fromRGB(30, 32, 40),
		Material = Enum.Material.DiamondPlate,
		Parent = model,
	})
	for _, x in { -HALF_W - 0.5, HALF_W + 0.5 } do
		Build.Part({
			Name = "Wall",
			Size = Vector3.new(1, 16, floorFront - floorBack),
			CFrame = origin * CFrame.new(x, 8, (floorFront + floorBack) / 2),
			Color = Color3.fromRGB(50, 52, 62),
			Material = Enum.Material.Metal,
			Parent = model,
		})
	end

	local lasers: { Laser } = {}
	local eggSpots = {}
	local function addLaser(kind: "Sweeper" | "Hurdle", center: number, phase: number)
		local visualSize = if kind == "Sweeper" then Vector3.new(0.8, 14, 0.8) else Vector3.new(HALF_W * 2, 0.6, 0.6)
		local hitSize = if kind == "Sweeper" then Vector3.new(0.4, 14, 0.4) else Vector3.new(HALF_W * 2, 0.35, 0.35)
		local visual = Build.Part({
			Name = kind .. "Beam",
			Size = visualSize,
			CFrame = origin * CFrame.new(0, 0, center),
			Color = RED,
			Material = Enum.Material.Neon,
			CanCollide = false,
			CanTouch = false,
			CanQuery = false,
			Parent = model,
		})
		Build.Light(visual, RED, 10, 1.5)
		local hitbox = Build.Part({
			Name = kind .. "Hitbox",
			Size = hitSize,
			CFrame = visual.CFrame,
			Transparency = 1,
			CanCollide = false,
			CanTouch = false,
			CanQuery = true,
			Parent = model,
		})
		table.insert(lasers, { Visual = visual, Hitbox = hitbox, Kind = kind, Center = center, Phase = phase })
	end

	for k = 1, sections do
		local center = -10 - (k - 1) * sectionLength
		-- Floor marking so players can see where each section starts
		Build.Part({
			Name = "Stripe",
			Size = Vector3.new(HALF_W * 2, 0.05, 0.6),
			CFrame = origin * CFrame.new(0, 0.03, center + sectionLength / 2),
			Color = Color3.fromRGB(255, 200, 40),
			Material = Enum.Material.Neon,
			CanCollide = false,
			Parent = model,
		})
		local phase = rng:NextNumber(0, math.pi * 2)
		-- Two egg spots per section, plus a hidden one hugging the wall where sweepers reach.
		for _ = 1, 2 do
			local spot = Vector3.new(rng:NextNumber(-10, 10), 0, center + rng:NextNumber(-8, 8))
			table.insert(eggSpots, { Position = (origin * CFrame.new(spot)).Position })
		end
		if k % 2 == 1 then
			local side = if rng:NextNumber() < 0.5 then -1 else 1
			table.insert(eggSpots, { Position = (origin * CFrame.new(side * 12.5, 0, center)).Position, Hidden = true })
		end
		if k % 2 == 1 then
			addLaser("Sweeper", center, phase)
			if band >= 3 then
				addLaser("Sweeper", center - 4, phase + math.pi)
			end
		else
			addLaser("Hurdle", center, phase)
		end
	end

	-- Animate every laser and check for hits every frame.
	local started = os.clock()
	local params = Build.CharacterOverlap({})
	local nextFilterRefresh = 0
	local conn = RunService.Heartbeat:Connect(function()
		local t = os.clock() - started
		for _, l in lasers do
			local cf
			if l.Kind == "Sweeper" then
				local x = math.sin(t * speed + l.Phase) * (HALF_W - 1.5)
				cf = origin * CFrame.new(x, 7, l.Center)
			else
				local z = l.Center + math.sin(t * speed + l.Phase) * 7
				cf = origin * CFrame.new(0, 1.2, z)
			end
			l.Visual.CFrame = cf
			l.Hitbox.CFrame = cf
		end

		if os.clock() >= nextFilterRefresh then
			nextFilterRefresh = os.clock() + 0.5
			local chars = {}
			for _, player in ctx.Active() do
				if player.Character then
					table.insert(chars, player.Character)
				end
			end
			params.FilterDescendantsInstances = chars
		end
		if #params.FilterDescendantsInstances == 0 then
			return
		end
		for _, l in lasers do
			for _, hit in workspace:GetPartsInPart(l.Hitbox, params) do
				local char = hit:FindFirstAncestorOfClass("Model")
				local player = char and game:GetService("Players"):GetPlayerFromCharacter(char)
				if player then
					ctx.Fail(player, "Zapped by a laser!")
				end
			end
		end
	end)

	return {
		Model = model,
		EggSpots = eggSpots,
		ArrivalOrigin = origin * CFrame.new(0, 0, 18),
		ExitOrigin = origin * CFrame.new(0, 0, -length - 16) * CFrame.Angles(0, math.pi, 0),
		Duration = duration,
		Cleanup = function()
			conn:Disconnect()
		end,
	}
end

return Floor
