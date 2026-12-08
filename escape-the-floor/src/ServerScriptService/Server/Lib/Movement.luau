--!strict
-- Movement: one place that decides a character's walk speed, so effects stack instead of overwriting
-- each other. Speed = (base speed from the floor modifier, or Config.Eggs.BaseSpeed) − carry penalty,
-- never below Config.Eggs.MinSpeed (unless the base itself is lower).
-- The values live as attributes on the Humanoid, so they reset automatically on respawn.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local Movement = {}

local function refresh(hum: Humanoid)
	local base = (hum:GetAttribute("BaseWalkSpeed") :: number?) or Config.Eggs.BaseSpeed
	local penalty = (hum:GetAttribute("CarryPenalty") :: number?) or 0
	hum.WalkSpeed = math.max(math.min(base, Config.Eggs.MinSpeed), base - penalty)
end

-- nil = back to normal
function Movement.SetBase(hum: Humanoid, speed: number?)
	hum:SetAttribute("BaseWalkSpeed", speed)
	refresh(hum)
end

function Movement.SetPenalty(hum: Humanoid, penalty: number)
	hum:SetAttribute("CarryPenalty", if penalty > 0 then penalty else nil)
	refresh(hum)
end

return Movement
