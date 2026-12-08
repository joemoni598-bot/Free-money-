--!strict
-- RichService: the core "get rich" loop.
--
--   Plots        Every player gets a vault plot on a ring around the plaza.
--   Vault pile   A real pile of gold and gems on your plot that grows with your Glow (log scale).
--   Money makers Fixed-price generators that earn Glow every second.
--   Coins        Coins spawn in the plaza; touch to collect (judged on the server).
--   Glow Rain    A server-wide coin shower on a fixed timer.
--   I'M RICH!    A shout every player sees; the client does the dive into the pile.
--   Milestones   Lifetime-earned milestones announced to the whole server.
--   Go Platinum  Rebirth: reset Glow and money makers for a permanent income boost.
--
-- COMPLIANCE: everything is deterministic. Fixed prices, fixed income, no chance, no wagering,
-- and Glow is never sold for Robux.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local DataService = require(script.Parent.DataService)
local ProgressionService = require(script.Parent.ProgressionService)
local RemoteGuard = require(script.Parent.RemoteGuard)

local RichService = {}

local R = Config.Rich
local C = Config.Colors

type Plot = {
	Index: number,
	Owner: Player?,
	Model: Model,
	Origin: CFrame,
	PileFolder: Folder,
	GenFolder: Folder,
	SignLabel: TextLabel,
	PileTier: number,
}

local plots: { Plot } = {}
local playerPlot: { [Player]: Plot } = {}
local lastShout: { [Player]: number } = {}
local coinFolder: Folder
local coinCount = 0

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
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

local function abbreviate(n: number): string
	local units = { "", "K", "M", "B", "T" }
	local i = 1
	while n >= 1000 and i < #units do
		n /= 1000
		i += 1
	end
	if i == 1 then
		return tostring(math.floor(n))
	end
	return (if n < 10 then ("%.2f") elseif n < 100 then ("%.1f") else ("%.0f")):format(n) .. units[i]
end
RichService.Abbreviate = abbreviate

function RichService.IncomeOf(data: { [string]: any }): number
	local base = 0
	for _, gen in R.Generators do
		base += gen.Income * (data.Generators[gen.Id] or 0)
	end
	return base * (1 + (data.Rebirths or 0) * R.RebirthIncomeBonus)
end

local function richTitle(totalEarned: number): string?
	local title = nil
	for _, m in R.Milestones do
		if totalEarned >= m.Amount then
			title = m.Title
		end
	end
	return title
end

--------------------------------------------------------------------------------
-- Plots
--------------------------------------------------------------------------------
local function buildPlot(index: number, root: Folder): Plot
	local angle = (index - 1) / R.PlotCount * math.pi * 2
	local pos = Vector3.new(math.cos(angle) * R.PlotRingRadius, 0, math.sin(angle) * R.PlotRingRadius)
	-- LookVector (-Z) points at the plaza; +Z is the back of the plot.
	local origin = CFrame.lookAt(pos, Vector3.new(0, 0, 0))
	local half = R.PlotSize / 2

	local model = Instance.new("Model")
	model.Name = "Plot_" .. index

	local pad = part({
		Name = "Pad",
		Size = Vector3.new(R.PlotSize, 1, R.PlotSize),
		CFrame = origin * CFrame.new(0, -0.5, 0),
		Color = C.Void,
		Material = Enum.Material.SmoothPlastic,
		Reflectance = 0.15,
	})
	pad.Parent = model
	model.PrimaryPart = pad

	-- Neon border
	for _, spec in {
		{ Vector3.new(R.PlotSize, 0.2, 0.4), CFrame.new(0, 0.05, -half) },
		{ Vector3.new(R.PlotSize, 0.2, 0.4), CFrame.new(0, 0.05, half) },
		{ Vector3.new(0.4, 0.2, R.PlotSize), CFrame.new(-half, 0.05, 0) },
		{ Vector3.new(0.4, 0.2, R.PlotSize), CFrame.new(half, 0.05, 0) },
	} do
		part({
			Name = "Border",
			Size = spec[1],
			CFrame = origin * spec[2],
			Color = C.Purple,
			Material = Enum.Material.Neon,
			CanCollide = false,
			Parent = model,
		})
	end

	-- Walkway from the plaza to the plot
	part({
		Name = "Walkway",
		Size = Vector3.new(8, 1, R.PlotRingRadius - 40 - half),
		CFrame = origin * CFrame.new(0, -0.5, -half - (R.PlotRingRadius - 40 - half) / 2),
		Color = C.Panel,
		Material = Enum.Material.SmoothPlastic,
		Reflectance = 0.1,
		Parent = model,
	})

	-- Back wall sign: "<Name>'s VAULT"
	local wall = part({
		Name = "SignWall",
		Size = Vector3.new(R.PlotSize, 10, 1),
		CFrame = origin * CFrame.new(0, 5, half - 0.5),
		Color = C.Void,
		Material = Enum.Material.SmoothPlastic,
		Parent = model,
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.LightInfluence = 0
	gui.Brightness = 2
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 30
	gui.Parent = wall
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.TextColor3 = C.Gold
	label.Text = "EMPTY VAULT"
	label.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = C.Purple
	stroke.Thickness = 3
	stroke.Parent = label

	local pileFolder = Instance.new("Folder")
	pileFolder.Name = "Pile"
	pileFolder.Parent = model
	local genFolder = Instance.new("Folder")
	genFolder.Name = "Generators"
	genFolder.Parent = model

	model:SetAttribute("PlotIndex", index)
	model.Parent = root
	CollectionService:AddTag(model, "VaultPlot")

	return {
		Index = index,
		Owner = nil,
		Model = model,
		Origin = origin,
		PileFolder = pileFolder,
		GenFolder = genFolder,
		SignLabel = label,
		PileTier = -1,
	}
end

local function pileTier(glow: number): number
	if glow < 10 then
		return 0
	end
	return math.clamp(math.floor(math.log10(glow)), 1, 12)
end

-- The gold mound plus coin stacks and gems. Rebuilt only when the tier changes.
local function rebuildPile(plot: Plot, tier: number)
	if plot.PileTier == tier then
		return
	end
	plot.PileTier = tier
	plot.PileFolder:ClearAllChildren()
	if tier == 0 then
		return
	end

	local center = plot.Origin * CFrame.new(0, 0, -1)
	local width = 6 + tier * 1.4
	local height = 0.6 + tier * 0.75

	-- Dome: a huge Ball part buried so only a cap of the right width and height shows. A Ball
	-- collides as a true sphere, so players can climb the pile and lie in their money.
	local half = width / 2
	local sphereRadius = (half * half + height * height) / (2 * height)
	local mound = part({
		Name = "GoldMound",
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * sphereRadius * 2,
		CFrame = center * CFrame.new(0, height - sphereRadius, 0),
		Color = C.Gold,
		Material = Enum.Material.Foil,
		Reflectance = 0.25,
	})
	mound.Parent = plot.PileFolder

	-- Height of the dome surface at distance r from its center (0 outside the cap).
	local function surfaceAt(r: number): number
		if r >= half then
			return 0
		end
		return math.sqrt(sphereRadius * sphereRadius - r * r) + (height - sphereRadius)
	end

	local rng = Random.new(plot.Index * 1000 + tier) -- same layout every rebuild
	local stacks = math.min(tier * 4, 44)
	for _ = 1, stacks do
		local a = rng:NextNumber(0, math.pi * 2)
		local r = rng:NextNumber(width * 0.3, width * 0.62)
		local h = rng:NextNumber(0.6, 1.2 + tier * 0.25)
		local x, z = math.cos(a) * r, math.sin(a) * r
		-- Height of the dome surface at this radius (clamped to the pad outside it).
		local surface = surfaceAt(r)
		part({
			Name = "CoinStack",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(h, 1.6, 1.6),
			CFrame = center * CFrame.new(x, surface + h / 2, z) * CFrame.Angles(0, 0, math.pi / 2),
			Color = C.Gold,
			Material = Enum.Material.Foil,
			Reflectance = 0.3,
			CanCollide = false,
			Parent = plot.PileFolder,
		})
	end
	for _ = 1, math.min(tier * 2, 24) do
		local a = rng:NextNumber(0, math.pi * 2)
		local r = rng:NextNumber(0, width * 0.4)
		local surface = surfaceAt(r)
		part({
			Name = "Gem",
			Size = Vector3.new(0.9, 0.9, 0.9),
			CFrame = center
				* CFrame.new(math.cos(a) * r, surface + 0.2, math.sin(a) * r)
				* CFrame.Angles(rng:NextNumber(0, 3), rng:NextNumber(0, 3), 0),
			Color = if rng:NextNumber() < 0.5 then C.Purple else C.Blue,
			Material = Enum.Material.Neon,
			CanCollide = false,
			Parent = plot.PileFolder,
		})
	end
end

-- One display per owned money maker along the back row, labelled with count and income.
local function rebuildGenerators(plot: Plot, data: { [string]: any })
	plot.GenFolder:ClearAllChildren()
	local half = R.PlotSize / 2
	local n = #R.Generators
	for i, gen in R.Generators do
		local owned = data.Generators[gen.Id] or 0
		if owned > 0 then
			local x = -half + 3 + (i - 1) * ((R.PlotSize - 6) / (n - 1))
			local size = 1.6 + i * 0.35
			local block = part({
				Name = gen.Id,
				Size = Vector3.new(size, size, size),
				CFrame = plot.Origin * CFrame.new(x, size / 2 + 0.6, half - 5),
				Color = gen.Color,
				Material = Enum.Material.Neon,
				Parent = plot.GenFolder,
			})
			part({
				Name = "Base",
				Size = Vector3.new(size + 1, 0.6, size + 1),
				CFrame = plot.Origin * CFrame.new(x, 0.3, half - 5),
				Color = C.Void,
				Material = Enum.Material.SmoothPlastic,
				Parent = plot.GenFolder,
			})
			local bb = Instance.new("BillboardGui")
			bb.Size = UDim2.fromOffset(160, 50)
			bb.StudsOffset = Vector3.new(0, size / 2 + 1.6, 0)
			bb.MaxDistance = 80
			bb.LightInfluence = 0
			bb.Parent = block
			local t = Instance.new("TextLabel")
			t.Size = UDim2.fromScale(1, 1)
			t.BackgroundTransparency = 1
			t.Font = Enum.Font.GothamBlack
			t.TextScaled = true
			t.TextColor3 = C.White
			t.Text = ("%s ×%d\n+%s/s"):format(gen.Name, owned, abbreviate(gen.Income * owned))
			t.Parent = bb
			local s = Instance.new("UIStroke")
			s.Thickness = 2
			s.Color = C.Void
			s.Parent = t
		end
	end
end

local function refreshPlot(player: Player, data: { [string]: any })
	local plot = playerPlot[player]
	if not plot then
		return
	end
	plot.SignLabel.Text = ("%s's VAULT\n%s %s"):format(
		string.upper(player.DisplayName),
		Config.Currency.Symbol,
		abbreviate(data.Glow)
	)
	rebuildPile(plot, pileTier(data.Glow))
end

local function plotSpawn(plot: Plot): CFrame
	-- Front of the plot, facing the vault.
	return plot.Origin * CFrame.new(0, 4, -R.PlotSize / 2 + 4) * CFrame.Angles(0, math.pi, 0)
end

local function sendHome(player: Player)
	local plot = playerPlot[player]
	local char = player.Character
	if plot and char then
		char:PivotTo(plotSpawn(plot))
	end
end

local function assignPlot(player: Player, data: { [string]: any })
	for _, plot in plots do
		if not plot.Owner then
			plot.Owner = player
			plot.Model:SetAttribute("OwnerUserId", player.UserId)
			playerPlot[player] = plot
			plot.PileTier = -1
			rebuildGenerators(plot, data)
			refreshPlot(player, data)
			player.CharacterAdded:Connect(function(char)
				char:WaitForChild("HumanoidRootPart", 10)
				task.wait(0.1)
				sendHome(player)
			end)
			if player.Character then
				sendHome(player)
			end
			return
		end
	end
	warn("[RichService] no free plot for " .. player.Name)
end

local function releasePlot(player: Player)
	local plot = playerPlot[player]
	if not plot then
		return
	end
	playerPlot[player] = nil
	plot.Owner = nil
	plot.Model:SetAttribute("OwnerUserId", nil)
	plot.SignLabel.Text = "EMPTY VAULT"
	plot.PileFolder:ClearAllChildren()
	plot.GenFolder:ClearAllChildren()
	plot.PileTier = -1
end

--------------------------------------------------------------------------------
-- Money makers and Go Platinum
--------------------------------------------------------------------------------
local function onBuy(player: Player, id: string)
	local gen = R.GeneratorById(id)
	local data = DataService.Get(player)
	if not gen or not data then
		return
	end
	local owned = data.Generators[id] or 0
	if owned >= R.MaxPerGenerator then
		RemoteGuard.Notify(player, gen.Name .. " is maxed out!", "info")
		return
	end
	local cost = R.CostOf(gen, owned)
	if not ProgressionService.SpendGlow(player, cost) then
		RemoteGuard.Notify(player, "Not enough Glow yet!", "error")
		return
	end
	data.Generators[id] = owned + 1
	ProgressionService.AddXp(player, 5 + math.floor(math.log10(cost + 1) * 5))
	local plot = playerPlot[player]
	if plot then
		rebuildGenerators(plot, data)
	end
	DataService.MarkChanged(player)
end

local function onGoPlatinum(player: Player)
	local data = DataService.Get(player)
	if not data then
		return
	end
	local cost = R.RebirthCost(data.Rebirths)
	if data.Glow < cost then
		RemoteGuard.Notify(player, ("You need %s %s to Go Platinum."):format(Config.Currency.Symbol, abbreviate(cost)), "error")
		return
	end
	data.Rebirths += 1
	data.Glow = Config.Currency.StartingAmount
	data.Generators = {}
	local plot = playerPlot[player]
	if plot then
		rebuildGenerators(plot, data)
	end
	DataService.MarkChanged(player)
	RemoteGuard.FireClient("RichBurst", player, "platinum", data.Rebirths)
	for _, p in Players:GetPlayers() do
		RemoteGuard.Notify(
			p,
			("💎 %s went PLATINUM %d! (+%d%% income forever)"):format(
				player.DisplayName,
				data.Rebirths,
				math.floor(data.Rebirths * R.RebirthIncomeBonus * 100)
			),
			"vip"
		)
	end
end

--------------------------------------------------------------------------------
-- Coins & Glow Rain
--------------------------------------------------------------------------------
local function coinValue(player: Player): number
	local data = DataService.Get(player)
	local income = if data then RichService.IncomeOf(data) else 0
	return R.CoinBaseValue + income * R.CoinIncomeSeconds
end

local function spawnCoin(position: Vector3, falling: boolean)
	coinCount += 1
	local coin = part({
		Name = "Coin",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.4, 2.4, 2.4),
		CFrame = CFrame.new(position) * CFrame.Angles(0, math.random() * math.pi * 2, 0),
		Color = C.Gold,
		Material = Enum.Material.Neon,
		Anchored = not falling,
		CanCollide = falling,
		CanTouch = true,
		CanQuery = false,
	})
	local collected = false
	coin.Touched:Connect(function(hit)
		if collected then
			return
		end
		local char = hit.Parent
		local player = char and Players:GetPlayerFromCharacter(char)
		if not player then
			return
		end
		-- The server checks distance itself; a client can't claim a coin from across the map.
		local root = (char :: Model):FindFirstChild("HumanoidRootPart") :: BasePart?
		if not root or (root.Position - coin.Position).Magnitude > 9 then
			return
		end
		collected = true
		local gained = ProgressionService.AddGlow(player, coinValue(player), true)
		RemoteGuard.FireClient("CoinCollected", player, coin.Position, gained)
		coin:Destroy()
	end)
	coin.Destroying:Connect(function()
		coinCount -= 1
	end)
	coin.Parent = coinFolder
	if falling then
		pcall(function()
			coin:SetNetworkOwner(nil) -- server owns the physics, so clients can't move coins
		end)
		task.delay(25, function()
			if coin.Parent then
				coin:Destroy()
			end
		end)
	else
		CollectionService:AddTag(coin, "SpinningCoin") -- clients spin these locally
	end
end

local function randomPlazaPoint(): Vector3
	local a = math.random() * math.pi * 2
	local r = math.sqrt(math.random()) * R.PlazaRadius
	return Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
end

local function glowRain()
	for _, p in Players:GetPlayers() do
		RemoteGuard.Notify(p, "✦ GLOW RAIN in the plaza! ✦", "vip")
		RemoteGuard.FireClient("RichBurst", p, "rain", 0)
	end
	for _ = 1, R.RainCoins do
		local pt = randomPlazaPoint()
		spawnCoin(pt + Vector3.new(0, 35 + math.random() * 25, 0), true)
		task.wait(0.05)
	end
end

--------------------------------------------------------------------------------
-- I'M RICH! shout and milestones
--------------------------------------------------------------------------------
local function onShout(player: Player)
	local now = os.clock()
	if now - (lastShout[player] or 0) < R.ShoutCooldown then
		return
	end
	lastShout[player] = now
	local data = DataService.Get(player)
	RemoteGuard.FireAll("RichShoutBroadcast", player, data and data.Glow or 0)
end

local function checkMilestones(player: Player, data: { [string]: any })
	for _, m in R.Milestones do
		local key = tostring(m.Amount)
		if data.TotalEarned >= m.Amount and not data.Milestones[key] then
			data.Milestones[key] = true
			player:SetAttribute("RichTitle", m.Title)
			RemoteGuard.FireClient("RichBurst", player, "milestone", m.Amount)
			ProgressionService.AddXp(player, 50 + math.floor(math.log10(m.Amount) * 20))
			for _, p in Players:GetPlayers() do
				RemoteGuard.Notify(p, ("⚡ %s is now a %s! ⚡"):format(player.DisplayName, m.Title), "levelup")
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Init
--------------------------------------------------------------------------------
function RichService.Init()
	local root = Instance.new("Folder")
	root.Name = "VaultPlots"
	root.Parent = workspace
	for i = 1, R.PlotCount do
		table.insert(plots, buildPlot(i, root))
	end

	coinFolder = Instance.new("Folder")
	coinFolder.Name = "Coins"
	coinFolder.Parent = workspace

	table.insert(ProgressionService.SnapshotExtenders, function(player, data, snapshot)
		snapshot.Income = RichService.IncomeOf(data)
		snapshot.Rebirths = data.Rebirths
		snapshot.RebirthCost = R.RebirthCost(data.Rebirths)
		snapshot.Generators = table.clone(data.Generators)
		snapshot.TotalEarned = data.TotalEarned
		snapshot.RichTitle = richTitle(data.TotalEarned)
	end)

	DataService.ProfileLoaded:Connect(function(player: Player, data)
		player:SetAttribute("RichTitle", richTitle(data.TotalEarned))
		assignPlot(player, data)
	end)
	DataService.ProfileChanged:Connect(function(player: Player, data)
		refreshPlot(player, data)
		checkMilestones(player, data)
	end)
	Players.PlayerRemoving:Connect(function(player)
		releasePlot(player)
		lastShout[player] = nil
	end)

	RemoteGuard.OnEvent("BuyGenerator", onBuy)
	RemoteGuard.OnEvent("GoPlatinum", onGoPlatinum)
	RemoteGuard.OnEvent("RichShout", onShout)

	-- Passive income, once per second.
	task.spawn(function()
		while true do
			task.wait(1)
			for _, player in Players:GetPlayers() do
				local data = DataService.Get(player)
				if data then
					local income = RichService.IncomeOf(data)
					if income > 0 then
						ProgressionService.AddGlow(player, income, true)
					end
				end
			end
		end
	end)

	-- Plaza coins
	task.spawn(function()
		while true do
			task.wait(R.CoinSpawnInterval)
			if coinCount < R.MaxCoins then
				spawnCoin(randomPlazaPoint() + Vector3.new(0, 1.6, 0), false)
			end
		end
	end)

	-- Glow Rain
	task.spawn(function()
		while true do
			task.wait(R.RainInterval)
			if #Players:GetPlayers() > 0 then
				glowRain()
			end
		end
	end)
end

return RichService
