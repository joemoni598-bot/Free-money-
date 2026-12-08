--!nonstrict
-- Config: game-wide tunables, shared by server and client. Never put secrets here, because clients
-- can read this module. Content catalogs (floors, eggs, creatures) will live in Shared/Content.

local Config = {}

Config.GameName = "ESCAPE THE FLOOR"
Config.MaxPlayers = 8 -- set the same value in Creator Hub → Places → Server Size

--------------------------------------------------------------------------------
-- Visual identity: Art Deco brass, velvet, and clover green
--------------------------------------------------------------------------------
Config.Colors = {
	Night = Color3.fromRGB(14, 16, 24), -- UI backdrops
	Panel = Color3.fromRGB(26, 30, 44),
	PanelLight = Color3.fromRGB(44, 50, 70),
	Clover = Color3.fromRGB(60, 220, 120), -- signature green
	CloverDark = Color3.fromRGB(20, 110, 60),
	Brass = Color3.fromRGB(230, 180, 80),
	Velvet = Color3.fromRGB(130, 30, 60),
	Marble = Color3.fromRGB(235, 232, 225),
	White = Color3.fromRGB(245, 245, 250),
	Muted = Color3.fromRGB(150, 155, 175),
	Good = Color3.fromRGB(90, 255, 160),
	Bad = Color3.fromRGB(255, 85, 100),
	Danger = Color3.fromRGB(255, 60, 40),
}

-- Rarity colors (used from Phase 4 onward)
Config.Rarities = {
	{ Name = "Common", Color = Color3.fromRGB(190, 190, 200) },
	{ Name = "Uncommon", Color = Color3.fromRGB(90, 220, 110) },
	{ Name = "Rare", Color = Color3.fromRGB(70, 150, 255) },
	{ Name = "Epic", Color = Color3.fromRGB(170, 80, 255) },
	{ Name = "Legendary", Color = Color3.fromRGB(255, 190, 40) },
	{ Name = "Mythic", Color = Color3.fromRGB(255, 60, 70) },
	{ Name = "Secret", Color = Color3.fromRGB(20, 20, 20) },
	{ Name = "Celestial", Color = Color3.fromRGB(255, 255, 255) },
}

--------------------------------------------------------------------------------
-- Currency: Cash is earned by playing. It is never sold for Robux, and eggs can never be bought.
--------------------------------------------------------------------------------
Config.Currency = {
	Name = "Cash",
	Symbol = "$",
	StartingAmount = 100,
	MaxAmount = 1e15,
}

--------------------------------------------------------------------------------
-- Data
--------------------------------------------------------------------------------
Config.Data = {
	StoreName = "MLD_Profiles_v2",
	AutosaveSeconds = 120,
	SessionLockSeconds = 30 * 60,
	MaxRetries = 5,
}

--------------------------------------------------------------------------------
-- Lobby & bases
-- Bases sit in a ring around the central elevator. Each base's front (its door) faces the elevator.
--------------------------------------------------------------------------------
Config.Lobby = {
	PlazaRadius = 46, -- round plaza around the elevator
	ElevatorPlinthSize = Vector3.new(18, 1, 18),
}

Config.Base = {
	Count = 8, -- one per player (matches MaxPlayers)
	RingRadius = 120, -- distance from the lobby center to each base center
	Size = Vector3.new(56, 1, 48), -- width (X) × depth (Z) of the base floor
	WallHeight = 14,
	DoorWidth = 10,
	StartingPads = 8, -- creature display pads at Base Level 1
	StartingIncubators = 2,
	-- Placeholder income until creatures exist (Phase 7 replaces this with creature income).
	StarterIncomePerSecond = 1,
	OfflineIncomeCapSeconds = 2 * 60 * 60,
	CashPadCooldown = 1,
}

--------------------------------------------------------------------------------
-- Elevator (Phase 2)
--------------------------------------------------------------------------------
Config.Elevator = {
	Capacity = 8,
	Countdown = 20, -- seconds once the first rider steps in
	FastCountdown = 5, -- countdown drops to this once FastThreshold riders are aboard
	FastThreshold = 4,
	DoorTime = 1.2, -- seconds for the doors to slide
	RideTime = 6, -- seconds of shaking and flickering before arrival
	ReturnTime = 3, -- seconds before the lobby elevator accepts riders again
	InteriorSize = Vector3.new(14, 14, 14),
	DoorWidth = 8,
	DoorHeight = 11,
}

--------------------------------------------------------------------------------
-- Runs (Phase 2 uses one placeholder floor; Phase 3 adds the real floor catalog)
--------------------------------------------------------------------------------
Config.Run = {
	FloorAltitude = 1500, -- floors are built high above the lobby, out of sight
	SlotSpacing = 600, -- distance between simultaneous runs
	MaxSlots = 8,
	FallMargin = 40, -- falling this far below a floor counts as failing
	EscapeBonusPerDepth = 50, -- Cash for escaping floor N = N × this
	FirstOutBonus = 0.5, -- first player out gets +50%
	LiftWait = 15, -- after the first escape, the Exit Lift leaves this many seconds later
	ModifierMinDepth = 4,
	ModifierChance = 0.3,
}

-- Difficulty band for a depth: 1 = depth 1–4, 2 = 5–9, 3 = 10–14, 4 = 15+
function Config.Run.Band(depth: number): number
	if depth <= 4 then
		return 1
	elseif depth <= 9 then
		return 2
	elseif depth <= 14 then
		return 3
	end
	return 4
end

--------------------------------------------------------------------------------
-- Eggs (Phase 4). The egg types and their spawn odds live in Shared/Eggs.
-- Eggs are only ever FOUND on floors. They can never be bought, with Cash or Robux.
--------------------------------------------------------------------------------
Config.Eggs = {
	BaseSpeed = 16, -- normal walk speed
	SpeedPerWeight = 1.2, -- every point of carried weight costs this much walk speed
	MinSpeed = 8, -- carrying can never slow you below this
	ShelfCapacity = 12, -- eggs your Egg Shelf holds (base upgrades raise this in Phase 7)
	PerFloorBase = 2, -- eggs on a floor = PerFloorBase + band + 1 per rider (max: the floor's spots)
	PickupRange = 12, -- server-side distance check on pickup
	HiddenSpotChance = 0.6, -- chance each hidden spot gets an egg
}

Config.GamePasses = {
	VIP = 0, -- fill in after creating the pass in Creator Hub
}

return Config
