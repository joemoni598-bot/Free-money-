--!strict
-- Floor: THE MOLTEN WORKS (obstacle: lava rise)
-- Climb a spiral of platforms around a stone pillar to the Exit Lift at the top while lava rises
-- from below. Touching the lava fails you.
--   Band 1: 12 platforms        Band 2: +crumbling platforms (every 3rd)
--   Band 3: faster lava, wider steps   Band 4: crumbling every 2nd platform
-- The lava is tweened smoothly for players. The kill height is worked out from the same timeline,
-- so what you see is what counts.

local TweenService = game:GetService("TweenService")

local Build = require(script.Parent.Parent.Lib.Build)

local Floor = {}

Floor.Name = "THE MOLTEN WORKS"
Floor.Hint = "The lava is rising. CLIMB to the Exit Lift at the top!"
Floor.Warning = "Lava below! Don't touch it." :: string?

local ROCK = Color3.fromRGB(45, 35, 35)
local GLOW = Color3.fromRGB(255, 110, 30)

function Floor.Build(origin: CFrame, ctx: any)
	local band: number = ctx.Band
	local model = Instance.new("Model")
	model.Name = "Floor_LavaRise"

	local count = 10 + band * 2
	local rise = math.min(4.2 + band * 0.2, 5)
	local stepAngle = math.rad(36 + band * 3)
	local radius = 15
	local topY = (count + 1) * rise
	local duration = 50 + count * 2.5 - band * 4
	local grace = 6

	-- Ground and the central pillar
	Build.Part({
		Name = "Ground",
		Size = Vector3.new(40, 1, 40),
		CFrame = origin * CFrame.new(0, -0.5, 0),
		Color = ROCK,
		Material = Enum.Material.Basalt,
		Parent = model,
	})
	Build.Part({
		Name = "Pillar",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(topY, 10, 10),
		CFrame = origin * CFrame.new(0, topY / 2, 0) * CFrame.Angles(0, 0, math.pi / 2),
		Color = ROCK,
		Material = Enum.Material.Rock,
		Parent = model,
	})

	-- Spiral platforms. The first one sits above the ground near the arrival cab (+Z side).
	local startAngle = math.pi / 2
	local lastAngle = startAngle
	local eggSpots = {}
	for i = 1, count do
		local a = startAngle + (i - 1) * stepAngle
		lastAngle = a
		local pos = Vector3.new(math.cos(a) * radius, i * rise, math.sin(a) * radius)
		local crumbles = (band >= 2 and i % 3 == 0) or (band >= 4 and i % 2 == 0)
		if i > 1 then
			table.insert(eggSpots, { Position = (origin * CFrame.new(pos + Vector3.new(0, 0.5, 0))).Position })
		end
		local plat = Build.Part({
			Name = "Step_" .. i,
			Size = Vector3.new(7, 1, 7),
			CFrame = origin * CFrame.new(pos) * CFrame.Angles(0, -a, 0),
			Color = if crumbles then Color3.fromRGB(120, 70, 40) else Color3.fromRGB(80, 70, 70),
			Material = if crumbles then Enum.Material.CrackedLava else Enum.Material.Slate,
			Parent = model,
		})
		if crumbles then
			-- Crumbles 0.8 s after someone lands on it, comes back 3 s later.
			local busy = false
			plat.Touched:Connect(function(hit)
				if busy or not hit.Parent or not hit.Parent:FindFirstChildOfClass("Humanoid") then
					return
				end
				busy = true
				plat.Color = GLOW
				task.wait(0.8)
				if not plat.Parent then
					return
				end
				plat.Transparency = 0.8
				plat.CanCollide = false
				task.wait(3)
				if not plat.Parent then
					return
				end
				plat.Transparency = 0
				plat.CanCollide = true
				plat.Color = Color3.fromRGB(120, 70, 40)
				busy = false
			end)
		end
	end

	-- The summit: a ledge in front of the Exit Lift, facing the last step.
	local dir = Vector3.new(math.cos(lastAngle), 0, math.sin(lastAngle))
	local summitCenter = Vector3.new(0, topY, 0)
	Build.Part({
		Name = "Summit",
		Size = Vector3.new(20, 1, 20),
		CFrame = origin * CFrame.lookAt(summitCenter - Vector3.new(0, 0.5, 0), summitCenter - Vector3.new(0, 0.5, 0) + dir),
		Color = Color3.fromRGB(90, 80, 75),
		Material = Enum.Material.Slate,
		Parent = model,
	})
	local exitPos = summitCenter - dir * 2
	local exitOrigin = origin * CFrame.lookAt(exitPos, exitPos + dir) -- doors face the last step

	-- Lava: starts below the ground and reaches the summit just before the collapse timer ends.
	local startY = -8
	local riseTime = duration - grace - 6
	local lava = Build.Part({
		Name = "Lava",
		Size = Vector3.new(90, 4, 90),
		CFrame = origin * CFrame.new(0, startY - 2, 0),
		Color = GLOW,
		Material = Enum.Material.Neon,
		CanCollide = false,
		Parent = model,
	})
	Build.Light(lava, GLOW, 40, 2)
	local started = math.huge -- set when the doors open (Start), so the ride doesn't eat into the grace time
	local function start()
		started = os.clock()
		task.delay(grace, function()
			if lava.Parent then
				TweenService:Create(
					lava,
					TweenInfo.new(riseTime, Enum.EasingStyle.Linear),
					{ CFrame = origin * CFrame.new(0, topY - 2 - 1, 0) }
				):Play()
			end
		end)
	end

	local function lavaTop(): number
		local t = math.clamp((os.clock() - started - grace) / riseTime, 0, 1)
		return startY + (topY - 1 - startY) * t
	end

	local function tick(_dt: number)
		local killY = origin.Y + lavaTop() + 0.3
		for _, player in ctx.Active() do
			local root = ctx.RootOf(player)
			if root and root.Position.Y - 3 < killY then -- root is ~3 studs above the feet
				ctx.Fail(player, "Burned by the lava!")
			end
		end
	end

	-- Hidden eggs on the ground behind the pillar: grab them before the lava gets there.
	table.insert(eggSpots, { Position = (origin * CFrame.new(0, 0, -16)).Position, Hidden = true })
	table.insert(eggSpots, { Position = (origin * CFrame.new(-16, 0, -6)).Position, Hidden = true })

	return {
		Model = model,
		EggSpots = eggSpots,
		ArrivalOrigin = origin * CFrame.new(0, 0, 28), -- on the +Z edge, doors facing the pillar
		ExitOrigin = exitOrigin,
		Duration = duration,
		Start = start,
		Tick = tick,
	}
end

return Floor
