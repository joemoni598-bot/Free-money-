--!strict
-- Server bootstrap: initializes services in dependency order.
-- Each service exposes Init(). Remotes are created first so clients never wait on missing ones.

local Services = script.Parent:WaitForChild("Services")

local ORDER = {
	"RemoteGuard", -- creates and secures all remotes
	"PolicyGate", -- PolicyService cache
	"DataService", -- profiles (yields per player, not here)
	"ProgressionService", -- Glow, XP, leaderstats
	"LeaderboardService", -- ordered stores and boards
	"WorldService", -- lighting and placeholder lounge (tags cabinets)
	"ReelRushService", -- arcade timing cabinets
}

for _, name in ORDER do
	local module = Services:FindFirstChild(name)
	assert(module and module:IsA("ModuleScript"), "Missing service " .. name)
	local service = require(module) :: any
	local ok, err = pcall(service.Init)
	if not ok then
		warn(("[Main] %s.Init failed: %s"):format(name, tostring(err)))
	end
end

print("[MY LUCKY DAY] server ready")
