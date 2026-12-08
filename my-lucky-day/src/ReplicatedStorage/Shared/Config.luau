--!nonstrict
-- Config: every tunable lives here, so designers can balance the game without touching logic.
-- Shared by server and client. Never put secrets here, because clients can read this module.

local Config = {}

Config.GameName = "MY LUCKY DAY"

--------------------------------------------------------------------------------
-- Palette
--------------------------------------------------------------------------------
Config.Colors = {
	Void = Color3.fromRGB(11, 8, 18),
	Panel = Color3.fromRGB(22, 15, 36),
	PanelLight = Color3.fromRGB(38, 26, 60),
	Purple = Color3.fromRGB(155, 48, 255),
	Gold = Color3.fromRGB(245, 197, 66),
	Blue = Color3.fromRGB(34, 184, 255),
	White = Color3.fromRGB(243, 238, 255),
	Muted = Color3.fromRGB(150, 135, 180),
	Good = Color3.fromRGB(90, 255, 170),
	Bad = Color3.fromRGB(255, 80, 120),
}

--------------------------------------------------------------------------------
-- Currency & progression
-- "Glow" is earned only by playing. It is NEVER sold for Robux (see docs/COMPLIANCE.md).
--------------------------------------------------------------------------------
Config.Currency = {
	Name = "Glow",
	Symbol = "✦",
	StartingAmount = 100,
	MaxAmount = 1e12,
}

Config.Progression = {
	MaxLevel = 100,
	-- XP needed to go from level L to L+1.
	XpForLevel = function(level: number): number
		return math.floor(100 * level ^ 1.35)
	end,
	-- Reputation titles by level threshold (ascending).
	Titles = {
		{ Level = 1, Title = "Newcomer" },
		{ Level = 5, Title = "Regular" },
		{ Level = 12, Title = "Night Owl" },
		{ Level = 20, Title = "Neon Star" },
		{ Level = 35, Title = "Lounge Legend" },
		{ Level = 50, Title = "Gold Icon" },
		{ Level = 75, Title = "Lucky Luminary" },
	},
	VipGlowBonus = 0.10, -- +10% Glow earned from play
}

--------------------------------------------------------------------------------
-- Data
--------------------------------------------------------------------------------
Config.Data = {
	StoreName = "MLD_Profiles_v1",
	AutosaveSeconds = 120,
	SessionLockSeconds = 30 * 60, -- a lock older than this is treated as stale
	MaxRetries = 5,
}

--------------------------------------------------------------------------------
-- Monetization IDs: fill these in after creating the passes and products in Creator Hub.
--------------------------------------------------------------------------------
Config.GamePasses = {
	VIP = 0,
}

--------------------------------------------------------------------------------
-- Reel Rush: arcade timing cabinet (replaces slot machines; see COMPLIANCE.md)
-- Every reel moves at a fixed, visible speed. The player stops each reel; the result
-- depends only on timing. There is NO randomness in the outcome.
--------------------------------------------------------------------------------
Config.ReelRush = {
	-- Neon shapes. Deliberately not 7 / BAR / cherry slot iconography.
	Symbols = { "★", "◆", "☾", "⚡", "♛", "❖", "●", "▲" },
	SymbolColors = {
		Color3.fromRGB(245, 197, 66),
		Color3.fromRGB(34, 184, 255),
		Color3.fromRGB(200, 170, 255),
		Color3.fromRGB(255, 230, 90),
		Color3.fromRGB(255, 120, 220),
		Color3.fromRGB(120, 255, 200),
		Color3.fromRGB(255, 90, 120),
		Color3.fromRGB(155, 48, 255),
	},
	ReelCount = 3,
	-- Symbols per second for each reel. Fixed, so players can learn the rhythm.
	ReelSpeeds = { 5.0, 6.5, 8.0 },
	RoundTimeout = 20, -- seconds before unstopped reels auto-stop with 0 points
	MaxLagCompensation = 0.25, -- seconds a client's stop time may lag the server
	-- Points per reel, by how far (in symbol units) the stop is from the target's center.
	PerfectWindow = 0.10,
	GreatWindow = 0.25,
	GoodWindow = 0.45,
	PerfectPoints = 300,
	GreatPoints = 180,
	GoodPoints = 80,
	AllPerfectBonus = 500,
	-- Rewards: points → XP/Glow. Capped per round so the game stays balanced.
	XpPerPoint = 0.2,
	GlowPerPoint = 0.05,
	CooldownSeconds = 1.5,
	PromptDistance = 10,
}

--------------------------------------------------------------------------------
-- Get Rich: money makers, coin rain, vault piles, Go Platinum (rebirth)
-- Everything here is deterministic: fixed prices, fixed income. No chance, no wagering.
--------------------------------------------------------------------------------
Config.Rich = {
	-- Money makers sit on your plot and earn Glow every second.
	-- Cost of the next one = BaseCost * CostGrowth ^ owned.
	Generators = {
		{ Id = "TipJar", Name = "Golden Tip Jar", BaseCost = 15, Income = 1, Color = Color3.fromRGB(245, 197, 66) },
		{ Id = "NeonSign", Name = "Neon Sign", BaseCost = 120, Income = 6, Color = Color3.fromRGB(155, 48, 255) },
		{ Id = "GoldPrinter", Name = "Gold Printer", BaseCost = 1_100, Income = 45, Color = Color3.fromRGB(255, 215, 90) },
		{ Id = "GemFountain", Name = "Gem Fountain", BaseCost = 12_000, Income = 320, Color = Color3.fromRGB(34, 184, 255) },
		{ Id = "LuckyStatue", Name = "Lucky Statue", BaseCost = 150_000, Income = 2_600, Color = Color3.fromRGB(255, 120, 220) },
		{ Id = "GlowReactor", Name = "Glow Reactor", BaseCost = 2_000_000, Income = 26_000, Color = Color3.fromRGB(120, 255, 200) },
		{ Id = "DiamondTower", Name = "Diamond Tower", BaseCost = 30_000_000, Income = 280_000, Color = Color3.fromRGB(200, 235, 255) },
	},
	CostGrowth = 1.15,
	MaxPerGenerator = 60,

	-- Go Platinum: reset your Glow and money makers for a permanent income boost.
	RebirthBaseCost = 10_000_000, -- × (rebirths + 1)
	RebirthIncomeBonus = 0.5, -- +50% income per rebirth

	-- Coin drops in the central plaza. Collected by touching (judged on the server).
	PlazaRadius = 38,
	MaxCoins = 35,
	CoinSpawnInterval = 0.6,
	CoinBaseValue = 5,
	CoinIncomeSeconds = 2, -- a coin is also worth this many seconds of your income
	-- Glow Rain: a server-wide coin shower on a fixed timer.
	RainInterval = 180,
	RainCoins = 70,

	-- "I'M RICH!" dive
	ShoutCooldown = 6,

	-- Milestones announced to the whole server (lifetime Glow earned).
	Milestones = {
		{ Amount = 10_000, Title = "Big Earner" },
		{ Amount = 100_000, Title = "Glow Baron" },
		{ Amount = 1_000_000, Title = "MILLIONAIRE" },
		{ Amount = 10_000_000, Title = "MULTI-MILLIONAIRE" },
		{ Amount = 100_000_000, Title = "TYCOON" },
		{ Amount = 1_000_000_000, Title = "BILLIONAIRE" },
	},

	PlotCount = 16,
	PlotRingRadius = 110,
	PlotSize = 36,
}

function Config.Rich.GeneratorById(id: string): { [string]: any }?
	for _, g in Config.Rich.Generators do
		if g.Id == id then
			return g
		end
	end
	return nil
end

function Config.Rich.CostOf(gen: { [string]: any }, owned: number): number
	return math.floor(gen.BaseCost * Config.Rich.CostGrowth ^ owned)
end

function Config.Rich.RebirthCost(rebirths: number): number
	return Config.Rich.RebirthBaseCost * (rebirths + 1)
end

--------------------------------------------------------------------------------
-- Leaderboards
--------------------------------------------------------------------------------
Config.Leaderboards = {
	GlobalStore = "MLD_ReelRush_AllTime_v1",
	WeeklyStorePrefix = "MLD_ReelRush_Week_v1_", -- + ISO year-week
	LevelStore = "MLD_Level_AllTime_v1",
	RichStore = "MLD_Richest_AllTime_v1",
	PageSize = 50,
	RefreshSeconds = 90,
}

return Config
