--!strict
-- Floor: THE GLASS GALLERY (obstacle: vanishing tiles)
-- A long grid of glass tiles over the void. In waves, some tiles flash RED and then vanish for a moment.
-- Read the warning, pick your path, and keep moving to the Exit Lift.
--   Deeper bands: more rows, more tiles per wave, shorter warnings, faster waves.

local Build = require(script.Parent.Parent.Lib.Build)

local Floor = {}

Floor.Name = "THE GLASS GALLERY"
Floor.Hint = "Tiles flash RED before they vanish. Watch your step!"
Floor.Warning = nil :: string?

local GLASS = Color3.fromRGB(170, 220, 255)
local WARN = Color3.fromRGB(255, 60, 60)

function Floor.Build(origin: CFrame, ctx: any)
	local band: number = ctx.Band
	local rng: Random = ctx.Rng
	local model = Instance.new("Model")
	model.Name = "Floor_VanishingTiles"

	local cols = 6
	local rows = 10 + band * 2
	local pitch = 6
	local tileSize = 5.5
	local waveInterval = math.max(1.6, 3.2 - band * 0.4)
	local warnTime = math.max(0.6, 1.2 - band * 0.15)
	local goneTime = 2
	local fraction = math.min(0.55, 0.3 + band * 0.07)
	local duration = 45 + rows * 1.5

	-- Start platform (+Z) with the arrival cab
	Build.Part({
		Name = "StartPlatform",
		Size = Vector3.new(36, 1, 24),
		CFrame = origin * CFrame.new(0, -0.5, 14),
		Color = Color3.fromRGB(60, 60, 80),
		Material = Enum.Material.Marble,
		Parent = model,
	})

	-- The tile grid, row 1 starts right after the platform (z = 2) and runs toward -Z
	local tiles: { Part } = {}
	for r = 1, rows do
		for c = 1, cols do
			local x = (c - (cols + 1) / 2) * pitch
			local z = 2 - (r - 0.5) * pitch
			local tile = Build.Part({
				Name = ("Tile_%d_%d"):format(r, c),
				Size = Vector3.new(tileSize, 0.6, tileSize),
				CFrame = origin * CFrame.new(x, -0.3, z),
				Color = GLASS,
				Material = Enum.Material.Glass,
				Transparency = 0.25,
				Parent = model,
			})
			table.insert(tiles, tile)
		end
	end

	-- Egg spots: on the glass itself (it still vanishes under you!)
	local eggSpots = {}
	for _, tile in tiles do
		table.insert(eggSpots, { Position = tile.Position + Vector3.new(0, 0.3, 0) })
	end
	-- Hidden: a lone ledge off the side of the grid, one jump away.
	local ledgeSide = if rng:NextNumber() < 0.5 then -1 else 1
	local ledge = Build.Part({
		Name = "SideLedge",
		Size = Vector3.new(4, 0.6, 4),
		CFrame = origin * CFrame.new(ledgeSide * 23, -0.3, 2 - rows * pitch / 2),
		Color = Color3.fromRGB(200, 160, 70),
		Material = Enum.Material.Metal,
		Parent = model,
	})
	table.insert(eggSpots, { Position = ledge.Position + Vector3.new(0, 0.3, 0), Hidden = true })

	-- End platform with the Exit Lift
	local endZ = 2 - rows * pitch
	Build.Part({
		Name = "EndPlatform",
		Size = Vector3.new(36, 1, 24),
		CFrame = origin * CFrame.new(0, -0.5, endZ - 12),
		Color = Color3.fromRGB(60, 60, 80),
		Material = Enum.Material.Marble,
		Parent = model,
	})

	-- Gallery frame: tall brass posts and hanging lights so the void feels huge
	for r = 0, rows, 3 do
		for _, x in { -20, 20 } do
			local post = Build.Part({
				Name = "Post",
				Size = Vector3.new(1, 18, 1),
				CFrame = origin * CFrame.new(x, 6, 2 - r * pitch),
				Color = Color3.fromRGB(200, 160, 70),
				Material = Enum.Material.Metal,
				Parent = model,
			})
			Build.Light(post, Color3.fromRGB(200, 220, 255), 18, 1)
		end
	end

	-- Waves
	local down: { [Part]: boolean } = {}
	local untilWave = waveInterval
	local function wave()
		local candidates = {}
		for _, t in tiles do
			if not down[t] then
				table.insert(candidates, t)
			end
		end
		local n = math.floor(#tiles * fraction)
		for _ = 1, math.min(n, #candidates) do
			local i = rng:NextInteger(1, #candidates)
			local tile = table.remove(candidates, i) :: Part
			down[tile] = true
			tile.Color = WARN
			tile.Material = Enum.Material.Neon
			task.delay(warnTime, function()
				if not tile.Parent then
					return
				end
				tile.Transparency = 1
				tile.CanCollide = false
				task.wait(goneTime)
				if not tile.Parent then
					return
				end
				tile.Transparency = 0.25
				tile.CanCollide = true
				tile.Color = GLASS
				tile.Material = Enum.Material.Glass
				down[tile] = nil
			end)
		end
	end

	local function tick(dt: number)
		untilWave -= dt
		if untilWave <= 0 then
			untilWave = waveInterval
			wave()
		end
	end

	return {
		Model = model,
		EggSpots = eggSpots,
		ArrivalOrigin = origin * CFrame.new(0, 0, 18),
		ExitOrigin = origin * CFrame.new(0, 0, endZ - 14) * CFrame.Angles(0, math.pi, 0),
		Duration = duration,
		Tick = tick,
	}
end

return Floor
