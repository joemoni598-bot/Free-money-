--!strict
-- RemoteGuard: the only place server code connects to remotes.
--
-- Every client→server call is:
--   1. rate-limited per player per remote (token bucket),
--   2. checked against the schema in Shared/Remotes (types, ranges, NaN/inf, lengths, extra args),
--   3. only then passed to the handler, wrapped in pcall so one bad call can't break the service.
-- Repeated violations are logged, and a player above the threshold is kicked.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage.Shared.Remotes)

local RemoteGuard = {}

local MAX_STRING_DEFAULT = 200
local VIOLATION_KICK_THRESHOLD = 40
local VIOLATION_WINDOW = 60

type Bucket = { tokens: number, last: number }

local buckets: { [Player]: { [string]: Bucket } } = {}
local violations: { [Player]: { count: number, windowStart: number } } = {}

local function isFiniteNumber(v: any): boolean
	return typeof(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function validateArg(spec: Remotes.ArgSpec, v: any): (boolean, string?)
	if v == nil then
		return spec.Optional == true, "missing arg"
	end
	local t = spec.Type
	if t == "number" or t == "int" then
		if not isFiniteNumber(v) then
			return false, "not a finite number"
		end
		if t == "int" and math.floor(v) ~= v then
			return false, "not an integer"
		end
		if spec.Min and v < spec.Min then
			return false, "below min"
		end
		if spec.Max and v > spec.Max then
			return false, "above max"
		end
		return true
	elseif t == "string" then
		if typeof(v) ~= "string" then
			return false, "not a string"
		end
		local len = utf8.len(v)
		if not len then
			return false, "invalid utf8"
		end
		if len > (spec.Max or MAX_STRING_DEFAULT) or len < (spec.Min or 0) then
			return false, "bad length"
		end
		if spec.OneOf and not table.find(spec.OneOf, v) then
			return false, "not an allowed value"
		end
		return true
	elseif t == "boolean" then
		return typeof(v) == "boolean", "not a boolean"
	end
	return false, "unknown spec type"
end

local function validateArgs(def: Remotes.Definition, ...: any): (boolean, string?)
	local specs = def.Args or {}
	local n = select("#", ...)
	if n > #specs then
		return false, "too many args"
	end
	for i, spec in specs do
		local ok, why = validateArg(spec, (select(i, ...)))
		if not ok then
			return false, ("arg %d: %s"):format(i, why or "?")
		end
	end
	return true
end

local function takeToken(player: Player, name: string, def: Remotes.Definition): boolean
	local rate = def.Rate or { Capacity = 10, PerSecond = 5 }
	local playerBuckets = buckets[player]
	if not playerBuckets then
		playerBuckets = {}
		buckets[player] = playerBuckets
	end
	local now = os.clock()
	local bucket = playerBuckets[name]
	if not bucket then
		bucket = { tokens = rate.Capacity, last = now }
		playerBuckets[name] = bucket
	end
	bucket.tokens = math.min(rate.Capacity, bucket.tokens + (now - bucket.last) * rate.PerSecond)
	bucket.last = now
	if bucket.tokens < 1 then
		return false
	end
	bucket.tokens -= 1
	return true
end

local function flag(player: Player, name: string, reason: string)
	local now = os.clock()
	local v = violations[player]
	if not v or now - v.windowStart > VIOLATION_WINDOW then
		v = { count = 0, windowStart = now }
		violations[player] = v
	end
	v.count += 1
	warn(("[RemoteGuard] %s (%d) %s: %s"):format(player.Name, player.UserId, name, reason))
	if v.count >= VIOLATION_KICK_THRESHOLD then
		player:Kick("Connection problem detected. Please rejoin.")
	end
end

local function getDef(name: string, direction: string): Remotes.Definition
	local def = Remotes.Definitions[name]
	assert(def, "Unknown remote " .. name)
	assert(def.Direction == direction, name .. " is not " .. direction)
	return def
end

-- Connects a validated handler to a client→server RemoteEvent.
function RemoteGuard.OnEvent(name: string, handler: (Player, ...any) -> ())
	local def = getDef(name, "ClientToServer")
	local remote = Remotes.Get(name) :: RemoteEvent
	remote.OnServerEvent:Connect(function(player: Player, ...)
		if not takeToken(player, name, def) then
			flag(player, name, "rate limited")
			return
		end
		local ok, why = validateArgs(def, ...)
		if not ok then
			flag(player, name, why or "invalid")
			return
		end
		local success, err = pcall(handler, player, ...)
		if not success then
			warn(("[RemoteGuard] handler %s errored: %s"):format(name, tostring(err)))
		end
	end)
end

-- Binds a validated handler to a client→server RemoteFunction. Invalid calls return nil.
function RemoteGuard.OnInvoke(name: string, handler: (Player, ...any) -> ...any)
	local def = getDef(name, "ClientToServer")
	local remote = Remotes.Get(name) :: RemoteFunction
	remote.OnServerInvoke = function(player: Player, ...)
		if not takeToken(player, name, def) then
			flag(player, name, "rate limited")
			return nil
		end
		local ok, why = validateArgs(def, ...)
		if not ok then
			flag(player, name, why or "invalid")
			return nil
		end
		local result = table.pack(pcall(handler, player, ...))
		if not result[1] then
			warn(("[RemoteGuard] invoke %s errored: %s"):format(name, tostring(result[2])))
			return nil
		end
		return table.unpack(result, 2, result.n)
	end
end

function RemoteGuard.FireClient(name: string, player: Player, ...: any)
	getDef(name, "ServerToClient")
	if player.Parent == Players then
		(Remotes.Get(name) :: RemoteEvent):FireClient(player, ...)
	end
end

function RemoteGuard.FireAll(name: string, ...: any)
	getDef(name, "ServerToClient");
	(Remotes.Get(name) :: RemoteEvent):FireAllClients(...)
end

-- Notify is a toast message shown by the HUD.
function RemoteGuard.Notify(player: Player, text: string, kind: string?)
	RemoteGuard.FireClient("Notify", player, text, kind or "info")
end

function RemoteGuard.Init()
	-- Create every remote up front so clients never wait on lazily-made ones.
	for name in Remotes.Definitions do
		Remotes.Get(name)
	end
	Players.PlayerRemoving:Connect(function(player)
		buckets[player] = nil
		violations[player] = nil
	end)
end

return RemoteGuard
