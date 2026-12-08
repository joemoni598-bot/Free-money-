--!strict
-- ProgressionService: Glow currency, XP, levels, reputation titles, leaderstats, VIP status,
-- and syncing profile snapshots to the owning client.
--
-- Glow is only ever ADDED by gameplay (AddGlow with a reason). Nothing here converts Robux to Glow.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Signal = require(ReplicatedStorage.Shared.Signal)

local DataService = require(script.Parent.DataService)
local RemoteGuard = require(script.Parent.RemoteGuard)

local ProgressionService = {}

ProgressionService.LeveledUp = Signal.new() -- (player, newLevel)

local vipCache: { [Player]: boolean } = {}

-- Other services add fields to the client snapshot here: fn(player, data, snapshot).
ProgressionService.SnapshotExtenders = {} :: { (Player, { [string]: any }, { [string]: any }) -> () }

function ProgressionService.TitleFor(level: number): string
	local title = Config.Progression.Titles[1].Title
	for _, entry in Config.Progression.Titles do
		if level >= entry.Level then
			title = entry.Title
		end
	end
	return title
end

function ProgressionService.IsVip(player: Player): boolean
	return vipCache[player] == true
end

local function refreshVip(player: Player)
	local passId = Config.GamePasses.VIP
	if passId == 0 then
		vipCache[player] = false
		return
	end
	local ok, owns = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, passId)
	vipCache[player] = ok and owns == true
	player:SetAttribute("VIP", vipCache[player])
end

-- The public snapshot sent to the owning client. Only what the UI needs.
function ProgressionService.Snapshot(player: Player): { [string]: any }?
	local data = DataService.Get(player)
	if not data then
		return nil
	end
	local snapshot = {
		Glow = data.Glow,
		Xp = data.Xp,
		Level = data.Level,
		XpToNext = Config.Progression.XpForLevel(data.Level),
		Title = ProgressionService.TitleFor(data.Level),
		IsVip = ProgressionService.IsVip(player),
		Stats = table.clone(data.Stats),
	}
	for _, extend in ProgressionService.SnapshotExtenders do
		extend(player, data, snapshot)
	end
	return snapshot
end

local function ensureLeaderstats(player: Player): Folder
	local folder = player:FindFirstChild("leaderstats") :: Folder?
	if folder then
		return folder
	end
	local f = Instance.new("Folder")
	f.Name = "leaderstats"
	local level = Instance.new("IntValue")
	level.Name = "Level"
	level.Parent = f
	local glow = Instance.new("IntValue")
	glow.Name = Config.Currency.Name
	glow.Parent = f
	f.Parent = player
	return f
end

local function sync(player: Player, data: { [string]: any })
	local stats = ensureLeaderstats(player)
	(stats:FindFirstChild("Level") :: IntValue).Value = data.Level;
	(stats:FindFirstChild(Config.Currency.Name) :: IntValue).Value = math.floor(data.Glow)
	player:SetAttribute("Level", data.Level)
	player:SetAttribute("Title", ProgressionService.TitleFor(data.Level))
	RemoteGuard.FireClient("ProfileUpdated", player, ProgressionService.Snapshot(player))
end

-- Adds earned Glow. `fromPlay` applies the VIP bonus (only to Glow earned by playing).
function ProgressionService.AddGlow(player: Player, amount: number, fromPlay: boolean?): number
	local data = DataService.Get(player)
	if not data or amount <= 0 then
		return 0
	end
	local bonus = if fromPlay and ProgressionService.IsVip(player) then Config.Progression.VipGlowBonus else 0
	local gained = math.floor(amount * (1 + bonus))
	data.Glow = math.min(Config.Currency.MaxAmount, data.Glow + gained)
	data.TotalEarned = math.min(Config.Currency.MaxAmount, (data.TotalEarned or 0) + gained)
	DataService.MarkChanged(player)
	return gained
end

-- Atomically checks and spends Glow. Returns true if the player could afford it.
function ProgressionService.SpendGlow(player: Player, amount: number): boolean
	local data = DataService.Get(player)
	if not data or amount < 0 or data.Glow < amount then
		return false
	end
	data.Glow -= amount
	DataService.MarkChanged(player)
	return true
end

function ProgressionService.AddXp(player: Player, amount: number)
	local data = DataService.Get(player)
	if not data or amount <= 0 then
		return
	end
	data.Xp += math.floor(amount)
	local leveled = false
	while data.Level < Config.Progression.MaxLevel do
		local need = Config.Progression.XpForLevel(data.Level)
		if data.Xp < need then
			break
		end
		data.Xp -= need
		data.Level += 1
		leveled = true
	end
	if data.Level >= Config.Progression.MaxLevel then
		data.Xp = 0
	end
	DataService.MarkChanged(player)
	if leveled then
		RemoteGuard.Notify(
			player,
			("Level %d! You are now a %s."):format(data.Level, ProgressionService.TitleFor(data.Level)),
			"levelup"
		)
		ProgressionService.LeveledUp:Fire(player, data.Level)
	end
end

function ProgressionService.Init()
	DataService.ProfileLoaded:Connect(function(player: Player, data)
		refreshVip(player)
		sync(player, data)
	end)
	DataService.ProfileChanged:Connect(sync)

	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, purchased)
		if purchased and passId == Config.GamePasses.VIP then
			vipCache[player] = true
			player:SetAttribute("VIP", true)
			RemoteGuard.Notify(player, "Welcome to VIP! The Sky Lounge is now open to you.", "vip")
			local data = DataService.Get(player)
			if data then
				sync(player, data)
			end
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		vipCache[player] = nil
	end)

	RemoteGuard.OnInvoke("GetProfile", function(player)
		return ProgressionService.Snapshot(player)
	end)
end

return ProgressionService
