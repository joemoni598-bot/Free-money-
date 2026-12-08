--!strict
-- EggService: eggs on floors, eggs on your back, eggs on your Egg Shelf.
--
--   * SPAWN: when a floor is built, RunManager hands us the floor's egg spots. We roll each egg on the
--     server with the odds in Shared/Eggs (hidden spots roll one band deeper).
--   * PICK UP: a ProximityPrompt on each egg. The server checks you're on that floor, close enough, and
--     have a free carry slot (data.Upgrades.Carry).
--   * CARRY: eggs stack on your back and slow you down by their weight (Lib/Movement).
--   * DROP: G key / DROP button drops the top egg at your feet (anyone on the floor can grab it).
--   * LOSE: fail a floor and every egg you carry drops where you were (or is lost if you fell).
--   * BANK: get home safely (Go Home after escaping) and the eggs go on your Egg Shelf and are saved.
--     A full shelf sells the extra eggs for their listed Cash value.
--
-- Nothing here can be bought. The client only ever asks to DROP; everything else is decided here.

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Eggs = require(ReplicatedStorage.Shared.Eggs)

local BaseService = require(script.Parent.BaseService)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local RemoteGuard = require(script.Parent.RemoteGuard)
local Movement = require(script.Parent.Parent.Lib.Movement)

local EggService = {}

local EG = Config.Eggs

export type Spot = { Position: Vector3, Hidden: boolean? }

-- What a player is standing on right now. RunManager sets this while they're out on a floor.
export type FloorContext = {
	Parent: Instance, -- where dropped eggs go (the run's folder)
	Band: number,
	Depth: number,
	CanPickup: (Player) -> boolean,
}

type Carried = { Type: string, Depth: number, Visual: BasePart? }

local carried: { [Player]: { Carried } } = {}
local floorOf: { [Player]: FloorContext } = {}
local rng = Random.new()

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------
local function rootOf(player: Player): BasePart?
	local char = player.Character
	return char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function capacityOf(player: Player): number
	local data = DataService.Get(player)
	return if data then data.Upgrades.Carry else 2
end

local function shelfCount(data: { [string]: any }): number
	local n = 0
	for _ in data.Eggs do
		n += 1
	end
	return n
end

local function rarityName(t: Eggs.EggType): string
	return Config.Rarities[t.Rarity].Name
end

-- An egg-shaped part: a sphere mesh stretched taller than it is wide.
local function eggPart(t: Eggs.EggType, scale: number): Part
	local p = Instance.new("Part")
	p.Name = "Egg_" .. t.Id
	p.Size = Vector3.new(1.6, 2.1, 1.6) * scale
	p.Color = t.Color
	p.Material = if t.Neon then Enum.Material.Neon else Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = false
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = p
	if t.Id == "Glitch" then
		-- The Glitch Egg looks broken on purpose: dark with a flickering purple edge.
		local box = Instance.new("SelectionBox")
		box.Adornee = p
		box.Color3 = Color3.fromRGB(200, 60, 255)
		box.LineThickness = 0.04
		box.Parent = p
	end
	return p
end

--------------------------------------------------------------------------------
-- Carry visuals, speed and client updates
--------------------------------------------------------------------------------
local function pushCarry(player: Player)
	if player.Parent ~= Players then
		return
	end
	local list = carried[player] or {}
	local ids, weight = {}, 0
	for _, egg in list do
		table.insert(ids, egg.Type)
		local t = Eggs.Get(egg.Type)
		weight += if t then t.Weight else 1
	end
	RemoteGuard.FireClient("EggEvent", player, "carry", {
		Eggs = ids,
		Capacity = capacityOf(player),
		Penalty = weight * EG.SpeedPerWeight,
		CanDrop = floorOf[player] ~= nil,
	})
end

local function refreshCarry(player: Player)
	local list = carried[player] or {}
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local torso = char and (char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso")) :: BasePart?

	local weight = 0
	for i, egg in list do
		local t = Eggs.Get(egg.Type) :: Eggs.EggType
		weight += t.Weight
		-- (Re)attach the visual to the current character, stacked up the back.
		if egg.Visual and (not egg.Visual.Parent or egg.Visual.Parent ~= char) then
			egg.Visual:Destroy()
			egg.Visual = nil
		end
		if not egg.Visual and torso and char then
			local v = eggPart(t, 0.55)
			v.Massless = true
			v.CanQuery = false
			v.CanTouch = false
			v.Anchored = false
			local col = (i - 1) % 2
			local row = (i - 1) // 2
			v.CFrame = torso.CFrame * CFrame.new((col - 0.5) * 0.9, -0.4 + row * 1.0, 0.95)
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = torso
			weld.Part1 = v
			weld.Parent = v
			v.Parent = char
			egg.Visual = v
		end
	end
	if hum then
		Movement.SetPenalty(hum, weight * EG.SpeedPerWeight)
	end
	pushCarry(player)
end

local function clearCarry(player: Player)
	for _, egg in carried[player] or {} do
		if egg.Visual then
			egg.Visual:Destroy()
		end
	end
	carried[player] = {}
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum then
		Movement.SetPenalty(hum, 0)
	end
end

--------------------------------------------------------------------------------
-- Eggs lying on a floor
--------------------------------------------------------------------------------
local placeEgg: (t: Eggs.EggType, position: Vector3, ctx: FloorContext, hidden: boolean, depth: number) -> ()

local function tryPickup(player: Player, part: BasePart, t: Eggs.EggType, ctx: FloorContext, depth: number): boolean
	if part:GetAttribute("Taken") or not part.Parent then
		return false
	end
	if floorOf[player] ~= ctx or not ctx.CanPickup(player) then
		return false
	end
	local root = rootOf(player)
	if not root or (root.Position - part.Position).Magnitude > EG.PickupRange then
		return false
	end
	local list = carried[player] or {}
	carried[player] = list
	if #list >= capacityOf(player) then
		RemoteGuard.Notify(player, "Your hands are full! Press G (or DROP) to drop an egg.", "warning")
		return false
	end
	part:SetAttribute("Taken", true)
	part:Destroy()
	table.insert(list, { Type = t.Id, Depth = depth, Visual = nil })
	refreshCarry(player)
	RemoteGuard.FireClient("EggEvent", player, "picked", { Type = t.Id })
	return true
end

placeEgg = function(t: Eggs.EggType, position: Vector3, ctx: FloorContext, hidden: boolean, depth: number)
	local egg = eggPart(t, 1)
	egg.Anchored = true
	egg.CanQuery = true
	egg.CFrame = CFrame.new(position + Vector3.new(0, 1.3, 0))
	egg:SetAttribute("EggType", t.Id)
	egg:SetAttribute("Hidden", hidden)

	local light = Instance.new("PointLight")
	light.Color = t.Color
	light.Range = if hidden then 6 else 10
	light.Brightness = if t.Rarity >= 4 then 2 else 1
	light.Parent = egg

	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(160, 40)
	gui.StudsOffset = Vector3.new(0, 2.2, 0)
	gui.MaxDistance = if hidden then 16 else 45
	gui.LightInfluence = 0
	gui.AlwaysOnTop = false
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextColor3 = Config.Rarities[t.Rarity].Color
	label.TextStrokeTransparency = 0.3
	label.Text = ("%s\n%s"):format(t.Name, rarityName(t))
	label.Parent = gui
	gui.Parent = egg

	if t.Rarity >= 5 then
		local sparkle = Instance.new("Sparkles")
		sparkle.SparkleColor = t.Color
		sparkle.Parent = egg
	end

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Pick up"
	prompt.ObjectText = ("%s (%s)"):format(t.Name, rarityName(t))
	prompt.HoldDuration = 0.15 + t.Weight * 0.15 -- heavier eggs take a moment to lift
	prompt.MaxActivationDistance = 8
	prompt.RequiresLineOfSight = false
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.Parent = egg
	prompt.Triggered:Connect(function(player)
		tryPickup(player, egg, t, ctx, depth)
	end)

	egg.Parent = ctx.Parent
	CollectionService:AddTag(egg, "FloorEgg")

	-- Slow spin and bob so eggs catch the eye.
	TweenService:Create(
		egg,
		TweenInfo.new(1.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ CFrame = egg.CFrame * CFrame.new(0, 0.5, 0) * CFrame.Angles(0, math.pi, 0) }
	):Play()
end

--------------------------------------------------------------------------------
-- Egg Shelf display at the base
--------------------------------------------------------------------------------
local function refreshShelf(player: Player)
	local base = BaseService.GetBase(player)
	local data = DataService.Get(player)
	if not base then
		return
	end
	local shelf = base.Shelf
	local old = shelf.Parent and shelf.Parent:FindFirstChild("ShelfEggs")
	if old then
		old:Destroy()
	end
	if not data then
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = "ShelfEggs"
	-- Sort rarest first so the best eggs sit at the front of the shelf.
	local list = {}
	for uid, egg in data.Eggs do
		local t = Eggs.Get(egg.Type)
		if t then
			table.insert(list, { Uid = uid, Type = t })
		end
	end
	table.sort(list, function(a, b)
		return a.Type.Rarity > b.Type.Rarity
	end)
	local perRow = 6
	for i, entry in list do
		local col = (i - 1) % perRow
		local row = (i - 1) // perRow
		local v = eggPart(entry.Type, 0.8)
		v.Anchored = true
		v.CFrame = shelf.CFrame * CFrame.new((col - (perRow - 1) / 2) * 2.5, shelf.Size.Y / 2 + 0.85 + row * 1.8, row * -0.6)
		v:SetAttribute("EggUid", entry.Uid)
		v.Parent = folder
	end
	folder.Parent = shelf.Parent
	base.ShelfLabel.Text = ("EGG SHELF  %d/%d"):format(#list, EG.ShelfCapacity)
end

--------------------------------------------------------------------------------
-- Public API (used by RunManager)
--------------------------------------------------------------------------------

-- Places eggs on a freshly built floor.
function EggService.SpawnOnFloor(spots: { Spot }, ctx: FloorContext, partySize: number)
	local open, hidden = {}, {}
	for _, spot in spots do
		table.insert(if spot.Hidden then hidden else open, spot)
	end
	local count = math.min(#open, EG.PerFloorBase + ctx.Band + partySize)
	for _ = 1, count do
		local spot = table.remove(open, rng:NextInteger(1, #open)) :: Spot
		placeEgg(Eggs.Roll(ctx.Band, rng:NextNumber()), spot.Position, ctx, false, ctx.Depth)
	end
	for _, spot in hidden do
		if rng:NextNumber() < EG.HiddenSpotChance then
			local band = math.min(ctx.Band + 1, Eggs.MaxBand)
			placeEgg(Eggs.Roll(band, rng:NextNumber()), spot.Position, ctx, true, ctx.Depth)
		end
	end
end

-- Set while the player is out on a floor (nil when they leave it).
function EggService.SetFloor(player: Player, ctx: FloorContext?)
	floorOf[player] = ctx
	pushCarry(player)
end

function EggService.CarriedCount(player: Player): number
	return #(carried[player] or {})
end

-- Drops the top egg at the player's feet. Returns true if one was dropped.
function EggService.DropOne(player: Player): boolean
	local ctx = floorOf[player]
	local list = carried[player]
	local root = rootOf(player)
	if not ctx or not list or #list == 0 or not root or not ctx.CanPickup(player) then
		return false
	end
	local egg = table.remove(list) :: Carried
	if egg.Visual then
		egg.Visual:Destroy()
	end
	local t = Eggs.Get(egg.Type) :: Eggs.EggType
	local feet = root.Position - Vector3.new(0, 3, 0) + root.CFrame.LookVector * 3
	placeEgg(t, feet, ctx, false, egg.Depth)
	refreshCarry(player)
	return true
end

-- Failed a floor: carried eggs drop where the player was (if that's still on the floor), else they're gone.
function EggService.LoseAll(player: Player, dropOnFloor: boolean)
	local list = carried[player]
	if not list or #list == 0 then
		return
	end
	local ctx = floorOf[player]
	local root = rootOf(player)
	if dropOnFloor and ctx and root then
		for i, egg in list do
			local t = Eggs.Get(egg.Type) :: Eggs.EggType
			local angle = i * 2.1
			local at = root.Position - Vector3.new(0, 3, 0) + Vector3.new(math.cos(angle), 0, math.sin(angle)) * 2.5
			placeEgg(t, at, ctx, false, egg.Depth)
		end
	end
	local n = #list
	clearCarry(player)
	RemoteGuard.FireClient("EggEvent", player, "lost", { Count = n })
	pushCarry(player)
end

-- Got home safely: everything carried goes on the Egg Shelf (and is saved).
function EggService.Bank(player: Player): number
	local list = carried[player]
	local data = DataService.Get(player)
	if not list or #list == 0 or not data then
		return 0
	end
	local banked, sold, soldCash = 0, 0, 0
	local best: Eggs.EggType? = nil
	for _, egg in list do
		local t = Eggs.Get(egg.Type) :: Eggs.EggType
		if shelfCount(data) < EG.ShelfCapacity then
			data.Eggs[HttpService:GenerateGUID(false)] = { Type = t.Id, FoundAt = os.time(), Depth = egg.Depth }
			banked += 1
		else
			sold += 1
			soldCash += t.SellValue
		end
		data.Stats.EggsFound += 1
		if not best or t.Rarity > best.Rarity then
			best = t
		end
	end
	clearCarry(player)
	if soldCash > 0 then
		soldCash = EconomyService.AddCash(player, soldCash, "ShelfOverflow")
	end
	DataService.MarkChanged(player)
	refreshShelf(player)
	RemoteGuard.FireClient("EggEvent", player, "banked", {
		Count = banked,
		Sold = sold,
		SoldCash = soldCash,
		Best = if best then best.Id else nil,
	})
	pushCarry(player)
	return banked + sold
end

function EggService.Init()
	EconomyService.SnapshotExtenders[#EconomyService.SnapshotExtenders + 1] = function(_player, data, snapshot)
		local counts: { [string]: number } = {}
		local total = 0
		for _, egg in data.Eggs do
			counts[egg.Type] = (counts[egg.Type] or 0) + 1
			total += 1
		end
		snapshot.ShelfEggs = counts
		snapshot.ShelfCount = total
		snapshot.ShelfCapacity = EG.ShelfCapacity
		snapshot.CarryCapacity = data.Upgrades.Carry
	end

	RemoteGuard.OnEvent("DropEgg", function(player: Player)
		EggService.DropOne(player)
	end)

	BaseService.BaseAssigned:Connect(function(player)
		refreshShelf(player)
		pushCarry(player)
	end)
	BaseService.BaseReleased:Connect(function(_player, base)
		local old = base.Shelf.Parent and base.Shelf.Parent:FindFirstChild("ShelfEggs")
		if old then
			old:Destroy()
		end
		base.ShelfLabel.Text = "EGG SHELF"
	end)

	-- Respawn: re-apply the carry slowdown (and visuals) to the new character.
	local function hook(player: Player)
		player.CharacterAdded:Connect(function()
			task.wait()
			if carried[player] and #carried[player] > 0 then
				refreshCarry(player)
			end
		end)
	end
	Players.PlayerAdded:Connect(hook)
	for _, player in Players:GetPlayers() do
		hook(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		-- Wait a moment: a DataService release hook may still bank these eggs before the profile saves.
		task.delay(5, function()
			carried[player] = nil
			floorOf[player] = nil
		end)
	end)
end

return EggService
