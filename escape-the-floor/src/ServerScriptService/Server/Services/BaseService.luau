--!strict
-- BaseService: personal bases.
--   * Builds Config.Base.Count bases in a ring around the lobby, each with its door facing the elevator.
--   * Assigns a free base when a player's profile loads and frees it when they leave.
--   * Spawns you at your base (and again after every respawn). GoHome teleports you back.
--   * Cash Pad: income collects in data.StoredCash, and stepping on your pad collects it.
--     (Phase 1 uses a small starter income; Phase 7 replaces it with creature income.)
--
-- Base layout, in local space (-Z faces the elevator, +Z is the back wall):
--   front wall with doorway, Cash Pad by the door, display pads in two rows,
--   incubators and the Egg Shelf at the back, upgrade terminal in the back corner.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Format)
local Signal = require(ReplicatedStorage.Shared.Signal)

local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local LobbyService = require(script.Parent.LobbyService)
local RemoteGuard = require(script.Parent.RemoteGuard)

local BaseService = {}

BaseService.BaseAssigned = Signal.new() -- (player, base)
BaseService.BaseReleased = Signal.new() -- (player, base)
-- Called (in order) when a player presses HOME, before they are teleported. RunManager uses this to
-- count it as giving up on a floor.
BaseService.GoHomeHooks = {} :: { (Player) -> () }

local C = Config.Colors
local B = Config.Base

export type Base = {
	Index: number,
	Owner: Player?,
	Model: Model,
	Origin: CFrame,
	SignLabel: TextLabel,
	CashLabel: TextLabel,
	CashPad: BasePart,
	Pads: { BasePart },
	Incubators: { BasePart },
	Shelf: BasePart,
	ShelfLabel: TextLabel,
	SpawnCFrame: CFrame,
}

local bases: { Base } = {}
local baseOf: { [Player]: Base } = {}
local lastCollect: { [Player]: number } = {}
local characterConns: { [Player]: RBXScriptConnection } = {}

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------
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

local function billboard(adornee: BasePart, text: string, color: Color3, offset: number): TextLabel
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromOffset(200, 50)
	bb.StudsOffset = Vector3.new(0, offset, 0)
	bb.MaxDistance = 60
	bb.LightInfluence = 0
	bb.Parent = adornee
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	label.TextColor3 = color
	label.Text = text
	label.Parent = bb
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2
	stroke.Color = C.Night
	stroke.Parent = label
	return label
end

-- Display pad positions for up to 30 pads (two side rows, then a center row).
-- Base Level 1 uses the first B.StartingPads.
function BaseService.PadLocalPositions(count: number): { Vector3 }
	local out = {}
	local halfW = B.Size.X / 2
	local rowZ = { -8, -1, 6, 13 } -- from the front of the base toward the back
	for _, z in rowZ do
		for _, x in { -halfW + 6, -halfW + 13, halfW - 13, halfW - 6 } do
			table.insert(out, Vector3.new(x, 0, z))
		end
	end
	for _, z in rowZ do
		for _, x in { -4, 4 } do
			table.insert(out, Vector3.new(x, 0, z + 3))
		end
	end
	while #out > count do
		table.remove(out)
	end
	return out
end

local function buildBase(index: number, root: Folder): Base
	local angle = (index - 1) / B.Count * math.pi * 2
	local center = Vector3.new(math.cos(angle), 0, math.sin(angle)) * B.RingRadius
	-- LookVector (-Z) points at the elevator. +Z is the back of the base.
	local origin = CFrame.lookAt(center, Vector3.new(0, 0, 0))
	local halfW, halfD = B.Size.X / 2, B.Size.Z / 2
	local h = B.WallHeight

	local model = Instance.new("Model")
	model.Name = "Base_" .. index

	local floor = part({
		Name = "Floor",
		Size = Vector3.new(B.Size.X, 1, B.Size.Z),
		CFrame = origin * CFrame.new(0, 0, 0),
		Color = C.Marble,
		Material = Enum.Material.Marble,
		Parent = model,
	})
	model.PrimaryPart = floor
	-- Clover-green trim around the floor edge
	part({
		Name = "Trim",
		Size = Vector3.new(B.Size.X + 1, 0.4, B.Size.Z + 1),
		CFrame = origin * CFrame.new(0, -0.1, 0),
		Color = C.CloverDark,
		Material = Enum.Material.SmoothPlastic,
		Parent = model,
	})

	-- Walls: a solid lower band plus glass above, so passers-by can admire (and plan to steal) your creatures.
	local function wall(size: Vector3, cf: CFrame)
		part({
			Name = "WallLower",
			Size = Vector3.new(size.X, 3, size.Z),
			CFrame = origin * cf * CFrame.new(0, 2, 0),
			Color = C.Velvet,
			Material = Enum.Material.SmoothPlastic,
			Parent = model,
		})
		part({
			Name = "WallGlass",
			Size = Vector3.new(size.X, h - 3, size.Z),
			CFrame = origin * cf * CFrame.new(0, 3.5 + (h - 3) / 2, 0),
			Color = Color3.fromRGB(200, 230, 255),
			Material = Enum.Material.Glass,
			Transparency = 0.65,
			Parent = model,
		})
	end
	wall(Vector3.new(B.Size.X, 0, 1), CFrame.new(0, 0, halfD - 0.5)) -- back
	wall(Vector3.new(1, 0, B.Size.Z), CFrame.new(-halfW + 0.5, 0, 0)) -- left
	wall(Vector3.new(1, 0, B.Size.Z), CFrame.new(halfW - 0.5, 0, 0)) -- right
	local sideW = (B.Size.X - B.DoorWidth) / 2
	wall(Vector3.new(sideW, 0, 1), CFrame.new(-halfW + sideW / 2, 0, -halfD + 0.5)) -- front left
	wall(Vector3.new(sideW, 0, 1), CFrame.new(halfW - sideW / 2, 0, -halfD + 0.5)) -- front right

	-- Roof frame (brass beams) so the base reads as a building from the lobby
	part({
		Name = "RoofBeamFront",
		Size = Vector3.new(B.Size.X, 1, 1.2),
		CFrame = origin * CFrame.new(0, h + 1, -halfD + 0.5),
		Color = C.Brass,
		Material = Enum.Material.Metal,
		Parent = model,
	})

	-- Door frame and the owner sign above the doorway (front face = -Z = toward the elevator)
	for _, x in { -B.DoorWidth / 2 - 0.4, B.DoorWidth / 2 + 0.4 } do
		part({
			Name = "DoorPost",
			Size = Vector3.new(0.8, h, 1.6),
			CFrame = origin * CFrame.new(x, h / 2 + 0.5, -halfD + 0.5),
			Color = C.Brass,
			Material = Enum.Material.Metal,
			Parent = model,
		})
	end
	local signBoard = part({
		Name = "SignBoard",
		Size = Vector3.new(B.DoorWidth + 14, 4, 0.6),
		CFrame = origin * CFrame.new(0, h + 3.5, -halfD - 0.2),
		Color = C.Night,
		Material = Enum.Material.SmoothPlastic,
		Parent = model,
	})
	local signLabel = LobbyService.Sign(signBoard, Enum.NormalId.Front, "AVAILABLE", C.Brass)

	-- Security door slot (Phase 8). For now a clover-green arch marks the entrance.
	part({
		Name = "DoorSlot",
		Size = Vector3.new(B.DoorWidth, 0.2, 2),
		CFrame = origin * CFrame.new(0, 0.6, -halfD + 0.5),
		Color = C.Clover,
		Material = Enum.Material.Neon,
		CanCollide = false,
		Parent = model,
	})

	-- Cash Pad, just inside the door on the left
	local cashPad = part({
		Name = "CashPad",
		Size = Vector3.new(6, 0.4, 6),
		CFrame = origin * CFrame.new(-B.DoorWidth / 2 - 5, 0.7, -halfD + 5),
		Color = C.Clover,
		Material = Enum.Material.Neon,
		Parent = model,
	})
	local cashLabel = billboard(cashPad, "$0", C.Good, 3)
	billboard(cashPad, "STEP TO COLLECT", C.White, 1.6).TextTransparency = 0.2
	CollectionService:AddTag(cashPad, "CashPad")

	-- Creature display pads
	local pads = {}
	for i, lp in BaseService.PadLocalPositions(B.StartingPads) do
		local pad = part({
			Name = "Pad_" .. i,
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(1, 5, 5),
			CFrame = origin * CFrame.new(lp + Vector3.new(0, 1, 0)) * CFrame.Angles(0, 0, math.pi / 2),
			Color = C.Marble,
			Material = Enum.Material.Marble,
			Parent = model,
		})
		pad:SetAttribute("PadIndex", i)
		part({
			Name = "PadRim",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.3, 5.6, 5.6),
			CFrame = origin * CFrame.new(lp + Vector3.new(0, 0.6, 0)) * CFrame.Angles(0, 0, math.pi / 2),
			Color = C.CloverDark,
			Material = Enum.Material.Neon,
			Parent = model,
		})
		table.insert(pads, pad)
	end

	-- Incubators along the back wall (glass domes on brass bases)
	local incubators = {}
	for i = 1, B.StartingIncubators do
		local x = -halfW + 8 + (i - 1) * 9
		local baseCf = origin * CFrame.new(x, 1.5, halfD - 5)
		local inc = part({
			Name = "Incubator_" .. i,
			Size = Vector3.new(5, 2, 5),
			CFrame = baseCf,
			Color = C.Brass,
			Material = Enum.Material.Metal,
			Parent = model,
		})
		inc:SetAttribute("IncubatorIndex", i)
		part({
			Name = "Dome",
			Shape = Enum.PartType.Ball,
			Size = Vector3.one * 4.6,
			CFrame = baseCf * CFrame.new(0, 2, 0),
			Color = Color3.fromRGB(200, 240, 255),
			Material = Enum.Material.Glass,
			Transparency = 0.6,
			CanCollide = false,
			Parent = model,
		})
		billboard(inc, "INCUBATOR " .. i .. "\n(empty)", C.White, 5.5)
		table.insert(incubators, inc)
	end

	-- Egg Shelf along the back wall, right side
	local shelf = part({
		Name = "EggShelf",
		Size = Vector3.new(16, 3, 3),
		CFrame = origin * CFrame.new(halfW - 14, 2, halfD - 3),
		Color = Color3.fromRGB(110, 70, 40),
		Material = Enum.Material.Wood,
		Parent = model,
	})
	local shelfLabel = billboard(shelf, "EGG SHELF", C.Brass, 5.5)

	-- Upgrade terminal in the back-right corner (opens in Phase 7)
	local terminal = part({
		Name = "UpgradeTerminal",
		Size = Vector3.new(3, 5, 2),
		CFrame = origin * CFrame.new(halfW - 4, 3, halfD - 3) * CFrame.Angles(0, math.rad(200), 0),
		Color = C.Night,
		Material = Enum.Material.SmoothPlastic,
		Parent = model,
	})
	billboard(terminal, "UPGRADES\n(coming soon)", C.Clover, 4.5)

	-- Spawn point: inside the base near the back, facing the door.
	local spawnCFrame = origin * CFrame.new(0, 4, halfD - 12)

	model:SetAttribute("BaseIndex", index)
	-- Always replicated, even with StreamingEnabled, so the client can find its base right away.
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	model.Parent = root
	CollectionService:AddTag(model, "PlayerBase")

	return {
		Index = index,
		Owner = nil,
		Model = model,
		Origin = origin,
		SignLabel = signLabel,
		CashLabel = cashLabel,
		CashPad = cashPad,
		Pads = pads,
		Incubators = incubators,
		Shelf = shelf,
		ShelfLabel = shelfLabel,
		SpawnCFrame = spawnCFrame,
	}
end

--------------------------------------------------------------------------------
-- Ownership
--------------------------------------------------------------------------------
function BaseService.GetBase(player: Player): Base?
	return baseOf[player]
end

function BaseService.GetBaseByModel(model: Instance): Base?
	for _, b in bases do
		if b.Model == model then
			return b
		end
	end
	return nil
end

-- Teleports a player's character into their base. Returns true if it worked.
function BaseService.SendHome(player: Player): boolean
	local base = baseOf[player]
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not base or not char or not hum or hum.Health <= 0 then
		return false
	end
	char:PivotTo(base.SpawnCFrame)
	return true
end

local function refreshCashLabel(base: Base, data: { [string]: any })
	base.CashLabel.Text = Config.Currency.Symbol .. Format.Short(data.StoredCash)
end

local function assign(player: Player, data: { [string]: any }, isNew: boolean)
	local base: Base? = nil
	for _, b in bases do
		if not b.Owner then
			base = b
			break
		end
	end
	if not base then
		-- Can only happen if Server Size is larger than the base count.
		warn("[BaseService] no free base for " .. player.Name .. "; set Server Size to " .. B.Count)
		RemoteGuard.Notify(player, "This server is full of bases. Please join another server.", "error")
		return
	end
	local b = base :: Base
	b.Owner = player
	baseOf[player] = b
	b.Model:SetAttribute("OwnerUserId", player.UserId)
	b.Model:SetAttribute("OwnerName", player.DisplayName)
	b.SignLabel.Text = string.upper(player.DisplayName) .. "'S BASE"
	refreshCashLabel(b, data)

	-- Offline income (capped) since the last session.
	if data.LastIncomeAt > 0 then
		local away = math.clamp(os.time() - data.LastIncomeAt, 0, B.OfflineIncomeCapSeconds)
		data.StoredCash += math.floor(away * BaseService.IncomePerSecond(player, data) * 0.5) -- 50% offline rate
	end
	data.LastIncomeAt = os.time()

	-- Spawn at the base now and after every respawn.
	characterConns[player] = player.CharacterAdded:Connect(function(char)
		char:WaitForChild("HumanoidRootPart", 10)
		task.wait() -- let the default spawn finish first
		BaseService.SendHome(player)
	end)
	BaseService.SendHome(player)

	RemoteGuard.FireClient("BaseAssigned", player, b.Model, isNew)
	if isNew then
		RemoteGuard.Notify(player, "Welcome to ESCAPE THE FLOOR! This is your base.", "good")
	end
	BaseService.BaseAssigned:Fire(player, b)
end

local function release(player: Player)
	local b = baseOf[player]
	if characterConns[player] then
		characterConns[player]:Disconnect()
		characterConns[player] = nil
	end
	lastCollect[player] = nil
	if not b then
		return
	end
	baseOf[player] = nil
	b.Owner = nil
	b.Model:SetAttribute("OwnerUserId", nil)
	b.Model:SetAttribute("OwnerName", nil)
	b.SignLabel.Text = "AVAILABLE"
	b.CashLabel.Text = "$0"
	BaseService.BaseReleased:Fire(player, b)
end

--------------------------------------------------------------------------------
-- Income & Cash Pad
--------------------------------------------------------------------------------

-- Income per second that accrues at the Cash Pad. Phase 7 replaces this with creature income.
function BaseService.IncomePerSecond(_player: Player, _data: { [string]: any }): number
	return B.StarterIncomePerSecond
end

local function onCashPadTouched(base: Base, hit: BasePart)
	local char = hit.Parent
	local player = char and Players:GetPlayerFromCharacter(char)
	if not player or base.Owner ~= player then
		return -- only the owner can collect, and visitors do nothing
	end
	local now = os.clock()
	if now - (lastCollect[player] or 0) < B.CashPadCooldown then
		return
	end
	lastCollect[player] = now
	local data = DataService.Get(player)
	if not data or data.StoredCash < 1 then
		return
	end
	local amount = math.floor(data.StoredCash)
	data.StoredCash -= amount
	local added = EconomyService.AddCash(player, amount, "CashPad")
	refreshCashLabel(base, data)
	RemoteGuard.FireClient("CashCollected", player, added, base.CashPad.Position)
end

--------------------------------------------------------------------------------
-- Init
--------------------------------------------------------------------------------
function BaseService.Init()
	local root = Instance.new("Folder")
	root.Name = "Bases"
	root.Parent = workspace
	for i = 1, B.Count do
		local b = buildBase(i, root)
		table.insert(bases, b)
		b.CashPad.Touched:Connect(function(hit)
			onCashPadTouched(b, hit)
		end)
	end

	DataService.ProfileLoaded:Connect(assign)
	Players.PlayerRemoving:Connect(function(player)
		local data = DataService.Get(player)
		if data then
			data.LastIncomeAt = os.time()
		end
		release(player)
	end)

	RemoteGuard.OnEvent("GoHome", function(player)
		for _, hook in BaseService.GoHomeHooks do
			hook(player)
		end
		if not BaseService.SendHome(player) then
			RemoteGuard.Notify(player, "Can't go home right now.", "error")
		end
	end)

	-- Income tick: once per second, for every player with a base.
	task.spawn(function()
		while true do
			task.wait(1)
			for player, b in baseOf do
				local data = DataService.Get(player)
				if data then
					data.StoredCash += BaseService.IncomePerSecond(player, data)
					data.LastIncomeAt = os.time()
					refreshCashLabel(b, data)
				end
			end
		end
	end)
end

return BaseService
