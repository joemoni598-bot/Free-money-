--!strict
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
-- Leaderboards
--------------------------------------------------------------------------------
Config.Leaderboards = {
	GlobalStore = "MLD_ReelRush_AllTime_v1",
	WeeklyStorePrefix = "MLD_ReelRush_Week_v1_", -- + ISO year-week
	LevelStore = "MLD_Level_AllTime_v1",
	PageSize = 50,
	RefreshSeconds = 90,
}

return Config
