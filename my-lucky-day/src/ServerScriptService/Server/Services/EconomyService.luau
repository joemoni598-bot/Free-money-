--!strict
-- EconomyService: the ONLY place Cash changes.
--   * AddCash / SpendCash. Every other service goes through these and never edits data.Cash directly.
--   * leaderstats (the player list in the top-right of the Roblox UI).
--   * Profile snapshots pushed to the owning client whenever data changes.
--
-- Cash is earned only through play. No path converts Robux into Cash or into eggs.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local DataService = require(script.Parent.DataService)
local RemoteGuard = require(script.Parent.RemoteGuard)

local EconomyService = {}

-- Other services add fields to the client snapshot: fn(player, data, snapshot).
EconomyService.SnapshotExtenders = {} :: { (Player, { [string]: any }, { [string]: any }) -> () }

local pendingSync: { [Player]: boolean } = {}

function EconomyService.Snapshot(player: Player): { [string]: any }?
	local data = DataService.Get(player)
	if not data then
		return nil
	end
	local snapshot: { [string]: any } = {
		Cash = data.Cash,
		StoredCash = data.StoredCash,
		Stats = table.clone(data.Stats),
		BaseLevel = data.Base.Level,
	}
	for _, extend in EconomyService.SnapshotExtenders do
		extend(player, data, snapshot)
	end
	return snapshot
end

local function ensureLeaderstats(player: Player): Folder
	local existing = player:FindFirstChild("leaderstats")
	if existing then
		return existing :: Folder
	end
	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"
	local cash = Instance.new("NumberValue")
	cash.Name = Config.Currency.Name
	cash.Parent = folder
	local depth = Instance.new("IntValue")
	depth.Name = "Deepest"
	depth.Parent = folder
	folder.Parent = player
	return folder
end

local function syncNow(player: Player)
	pendingSync[player] = nil
	local data = DataService.Get(player)
	if not data or player.Parent ~= Players then
		return
	end
	local stats = ensureLeaderstats(player);
	(stats:FindFirstChild(Config.Currency.Name) :: NumberValue).Value = math.floor(data.Cash);
	(stats:FindFirstChild("Deepest") :: IntValue).Value = data.Stats.DeepestDepth
	RemoteGuard.FireClient("ProfileUpdated", player, EconomyService.Snapshot(player))
end

-- Coalesces many changes in one frame into a single network update.
local function scheduleSync(player: Player)
	if pendingSync[player] then
		return
	end
	pendingSync[player] = true
	task.defer(syncNow, player)
end

function EconomyService.GetCash(player: Player): number
	local data = DataService.Get(player)
	return if data then data.Cash else 0
end

-- Adds Cash. `reason` is for logs and analytics. Returns the amount actually added.
function EconomyService.AddCash(player: Player, amount: number, reason: string): number
	local data = DataService.Get(player)
	if not data or amount ~= amount or amount <= 0 then
		return 0
	end
	local before = data.Cash
	data.Cash = math.min(Config.Currency.MaxAmount, data.Cash + math.floor(amount))
	local added = data.Cash - before
	if added > 0 then
		DataService.MarkChanged(player)
	end
	return added
end

-- Spends Cash only if the player can afford it. Returns true on success.
function EconomyService.SpendCash(player: Player, amount: number, reason: string): boolean
	local data = DataService.Get(player)
	amount = math.floor(amount)
	if not data or amount ~= amount or amount < 0 or data.Cash < amount then
		return false
	end
	data.Cash -= amount
	DataService.MarkChanged(player)
	return true
end

function EconomyService.Init()
	DataService.ProfileLoaded:Connect(function(player: Player)
		syncNow(player)
	end)
	DataService.ProfileChanged:Connect(function(player: Player)
		scheduleSync(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		pendingSync[player] = nil
	end)
	RemoteGuard.OnInvoke("GetProfile", function(player)
		return EconomyService.Snapshot(player)
	end)
end

return EconomyService
