--!strict
-- Server bootstrap: initializes services in dependency order.
-- Each service exposes Init() and optionally Start(). Remotes are created first so clients never
-- wait on missing ones.

local Services = script.Parent:WaitForChild("Services")

local ORDER = {
	"RemoteGuard", -- creates and secures every remote
	"PolicyGate", -- PolicyService cache
	"DataService", -- player profiles (players load in Start, after every Init)
	"EconomyService", -- Cash, leaderstats, client snapshots
	"LobbyService", -- lighting and lobby geometry
	"BaseService", -- personal bases, spawning, Cash Pad
	"EggService", -- eggs on floors, on your back and on your Egg Shelf
	"RunManager", -- floor runs: build, escape checks, rewards, cleanup
	"ElevatorService", -- the shared lobby elevator
	-- Later phases add: "HatchService", "CreatureService", …
}

local services = {}
for _, name in ORDER do
	local module = Services:FindFirstChild(name)
	assert(module and module:IsA("ModuleScript"), "Missing service " .. name)
	local service = require(module) :: any
	services[name] = service
	local ok, err = pcall(service.Init)
	if not ok then
		warn(("[Main] %s.Init failed: %s"):format(name, tostring(err)))
	end
end

-- Start runs after every Init, so all listeners are connected before players load.
for _, name in ORDER do
	local service = services[name]
	if service.Start then
		task.spawn(service.Start)
	end
end

print("[ESCAPE THE FLOOR] server ready")
