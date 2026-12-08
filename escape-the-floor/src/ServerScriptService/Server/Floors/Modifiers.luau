--!strict
-- Floor modifiers: a random twist on deeper floors (from depth Config.Run.ModifierMinDepth,
-- at chance Config.Run.ModifierChance). They're announced on the red DANGER screen.
--   Apply/Restore run on the server for each player on the floor.
--   Client-side effects (Lights Out darkness) are applied by the client from the modifier Id.

export type Modifier = {
	Id: string,
	Name: string,
	Warning: string,
	DurationScale: number?,
	Apply: ((Humanoid) -> ())?,
	Restore: ((Humanoid) -> ())?,
}

local Modifiers: { Modifier } = {
	{
		Id = "LightsOut",
		Name = "LIGHTS OUT",
		Warning = "LIGHTS OUT: the power is failing. Stay close to your flashlight.",
	},
	{
		Id = "MoonJump",
		Name = "MOON JUMP",
		Warning = "MOON JUMP: gravity is broken. Watch your landing!",
		Apply = function(hum)
			hum.UseJumpPower = true
			hum.JumpPower = 78
		end,
		Restore = function(hum)
			hum.JumpPower = 50
		end,
	},
	{
		Id = "HeavyBoots",
		Name = "HEAVY BOOTS",
		Warning = "HEAVY BOOTS: everyone moves slower down here.",
		Apply = function(hum)
			hum.WalkSpeed = 11
		end,
		Restore = function(hum)
			hum.WalkSpeed = 16
		end,
	},
	{
		Id = "Rush",
		Name = "RUSH HOUR",
		Warning = "RUSH HOUR: this floor collapses 25% faster!",
		DurationScale = 0.75,
	},
}

return Modifiers
