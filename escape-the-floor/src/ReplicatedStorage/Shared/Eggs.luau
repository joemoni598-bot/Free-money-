--!strict
-- Eggs: every egg type and its spawn odds. Shared, so the client shows exactly the odds the server uses.
--
-- Eggs are only ever FOUND on floors. There is no egg shop, and no way to buy eggs or better odds.
--
-- Spawn odds depend on the difficulty BAND of the floor (Config.Run.Band):
--   band 1 = floors 1–4, band 2 = 5–9, band 3 = 10–14, band 4 = 15+.
-- HIDDEN spots (off the main path, harder to reach) roll one band deeper. "Band 5" exists only for
-- hidden spots on band 4 floors.

local Eggs = {}

export type EggType = {
	Id: string,
	Name: string,
	Rarity: number, -- index into Config.Rarities (1 = Common … 8 = Celestial)
	Color: Color3,
	Weight: number, -- carry weight: heavier eggs slow you down more
	SellValue: number, -- Cash if your Egg Shelf is full when you bank it
	Neon: boolean,
}

Eggs.Types = {
	{ Id = "Pebble", Name = "Pebble Egg", Rarity = 1, Color = Color3.fromRGB(170, 165, 160), Weight = 1, SellValue = 25, Neon = false },
	{ Id = "Moss", Name = "Moss Egg", Rarity = 2, Color = Color3.fromRGB(90, 190, 90), Weight = 1, SellValue = 60, Neon = false },
	{ Id = "Tide", Name = "Tide Egg", Rarity = 3, Color = Color3.fromRGB(60, 150, 255), Weight = 1.5, SellValue = 150, Neon = false },
	{ Id = "Ember", Name = "Ember Egg", Rarity = 4, Color = Color3.fromRGB(170, 70, 255), Weight = 2, SellValue = 400, Neon = true },
	{ Id = "Sunburst", Name = "Sunburst Egg", Rarity = 5, Color = Color3.fromRGB(255, 190, 40), Weight = 2.5, SellValue = 1000, Neon = true },
	{ Id = "Void", Name = "Void Egg", Rarity = 6, Color = Color3.fromRGB(255, 50, 70), Weight = 3, SellValue = 2500, Neon = true },
	{ Id = "Glitch", Name = "Glitch Egg", Rarity = 7, Color = Color3.fromRGB(25, 25, 30), Weight = 3, SellValue = 6000, Neon = false },
	{ Id = "Starfall", Name = "Starfall Egg", Rarity = 8, Color = Color3.fromRGB(255, 255, 255), Weight = 4, SellValue = 15000, Neon = true },
} :: { EggType }

-- Spawn weights per band, in the same order as Eggs.Types. Each column is turned into % below.
--                     band:   1     2     3     4     5 (hidden, band 4)
Eggs.SpawnWeights = {
	Pebble = { 60, 45, 32, 22, 14 },
	Moss = { 28, 32, 30, 26, 22 },
	Tide = { 10, 16, 22, 24, 26 },
	Ember = { 2, 6, 11, 16, 20 },
	Sunburst = { 0, 1, 4, 8, 11 },
	Void = { 0, 0, 0.8, 3, 5 },
	Glitch = { 0, 0, 0.2, 0.8, 1.5 },
	Starfall = { 0, 0, 0, 0.2, 0.5 },
} :: { [string]: { number } }

Eggs.MaxBand = 5

local byId: { [string]: EggType } = {}
for _, t in Eggs.Types do
	byId[t.Id] = t
end

function Eggs.Get(id: string): EggType?
	return byId[id]
end

-- Chance (0–1) of each egg type at a band. Returns { { Type, Chance } } in rarity order.
function Eggs.Odds(band: number): { { Type: EggType, Chance: number } }
	band = math.clamp(band, 1, Eggs.MaxBand)
	local total = 0
	for _, t in Eggs.Types do
		total += Eggs.SpawnWeights[t.Id][band]
	end
	local list = {}
	for _, t in Eggs.Types do
		table.insert(list, { Type = t, Chance = Eggs.SpawnWeights[t.Id][band] / total })
	end
	return list
end

-- Weighted roll. `roll` is a number in [0, 1) from the server's RNG.
function Eggs.Roll(band: number, roll: number): EggType
	local odds = Eggs.Odds(band)
	for _, entry in odds do
		roll -= entry.Chance
		if roll < 0 then
			return entry.Type
		end
	end
	return odds[1].Type
end

-- "12.5%" / "0.20%" style text for odds displays.
function Eggs.FormatChance(chance: number): string
	local pct = chance * 100
	if pct >= 10 then
		return ("%.0f%%"):format(pct)
	elseif pct >= 1 then
		return ("%.1f%%"):format(pct)
	end
	return ("%.2f%%"):format(pct)
end

return Eggs
