--!strict
-- Floor catalog: which floors can appear at which depth, and how often.
--
-- Every floor module (a ModuleScript in this folder) provides:
--   Floor.Name      string        shown on the reveal card, e.g. "THE MOLTEN WORKS"
--   Floor.Hint      string        one line under the name
--   Floor.Warning   string?       red DANGER screen text for dangerous floors
--   Floor.Build(origin: CFrame, ctx) -> {
--       Model: Model,             everything the floor built
--       ArrivalOrigin: CFrame,    arrival cab (doors face into the floor)
--       ExitOrigin: CFrame,       Exit Lift
--       Duration: number,         seconds before the floor collapses
--       EggSpots: { { Position: Vector3, Hidden: boolean? } }?   world positions on a surface where
--                                 eggs may spawn; Hidden spots roll one band deeper (EggService)
--       Start: (() -> ())?,       called when the arrival doors open (start hazard timelines here)
--       Tick: ((dt: number) -> ())?,  hazard logic, called 4 times a second
--       Cleanup: (() -> ())?,     disconnect anything Build connected
--   }
--
-- ctx (built by RunManager):
--   ctx.Depth, ctx.Band (1 = depth 1–4, 2 = 5–9, 3 = 10–14, 4 = 15+), ctx.Rng (Random)
--   ctx.Active()            → { Player }  players still on the floor
--   ctx.RootOf(player)      → BasePart?   their HumanoidRootPart, if alive
--   ctx.Fail(player, reason)              knock them off the floor (hazard hit)
--
-- Phase 9 adds boss, PvP and secret floors.

export type Entry = {
	Module: string,
	Category: "Tutorial" | "Obstacle" | "Boss" | "PvP" | "Secret",
	MinDepth: number,
	MaxDepth: number?,
	Weight: number,
}

local Catalog: { Entry } = {
	-- Only picked for a party where someone has never escaped a floor yet.
	{ Module = "WaitingRoom", Category = "Tutorial", MinDepth = 1, MaxDepth = 1, Weight = 0 },

	{ Module = "LavaRise", Category = "Obstacle", MinDepth = 1, Weight = 10 },
	{ Module = "VanishingTiles", Category = "Obstacle", MinDepth = 1, Weight = 10 },
	{ Module = "LaserHall", Category = "Obstacle", MinDepth = 2, Weight = 10 },
}

return Catalog
