--!strict
-- DataService: session-locked player profiles on DataStoreService.
--
-- * Load uses UpdateAsync to claim a session lock (JobId + timestamp), so two servers can never
--   write the same profile at once. If another live server holds the lock (fast server hop),
--   we retry with backoff and kick on failure rather than risk data loss.
-- * Saves go through UpdateAsync, which checks that we still own the lock.
-- * Autosave runs every Config.Data.AutosaveSeconds, on leave, and in BindToClose.
-- * When DataStores are unavailable (Studio without API access), profiles still work but are
--   marked non-persistent, so nothing is overwritten.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Signal = require(ReplicatedStorage.Shared.Signal)

local DataService = {}

DataService.ProfileLoaded = Signal.new() -- (player, data, isFirstJoin)
DataService.ProfileChanged = Signal.new() -- (player, data)
-- fn(player), called right before a leaving player's profile is saved and released.
DataService.ReleaseHooks = {} :: { (Player) -> () }


local SCHEMA_VERSION = 1

local DEFAULT_DATA = {
	Version = SCHEMA_VERSION,
	Cash = Config.Currency.StartingAmount,
	StoredCash = 0, -- income waiting at the base's Cash Pad
	LastIncomeAt = 0, -- unix time of the last income tick (for capped offline income)
	Stats = {
		FloorsEscaped = 0,
		DeepestDepth = 0,
		EggsFound = 0,
		Hatches = 0,
		Steals = 0,
		TimesStolenFrom = 0,
		PlaySeconds = 0,
	},
	Eggs = {}, -- [uid] = { Type, FoundAt, Depth }   (Phase 4: eggs on your Egg Shelf)
	Incubators = {}, -- [slot] = { EggUid, Type, StartedAt, Duration }   (Phase 5)
	Creatures = {}, -- [uid] = { Id, Mutation, Pad, HatchedAt, Vaulted }   (Phase 6)
	Index = {}, -- [creatureId] = { Count, Mutations = {} }   (Phase 6)
	Base = {
		Level = 1,
		Theme = "Default",
		Security = { Lock = 1, Alarm = 0, Cameras = 0, Traps = 0 },
	},
	Upgrades = { Carry = 2, IncubatorSpeed = 0 },
	Cosmetics = {},
	Achievements = {},
	Daily = {},
	ProcessedReceipts = {}, -- [purchaseId] = unixTime (idempotent ProcessReceipt)
	TutorialDone = false,
	FirstJoin = 0,
}

type Profile = {
	Data: { [string]: any },
	Persistent: boolean,
	Released: boolean,
	JoinedAt: number,
}

local store: DataStore? = nil
local profiles: { [Player]: Profile } = {}
local LOCK_ID = if game.JobId ~= "" then game.JobId else ("studio-" .. HttpService:GenerateGUID(false))

local function deepCopy<T>(t: T): T
	if typeof(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t :: any do
		out[k] = deepCopy(v)
	end
	return out :: any
end

-- Fill in keys added to DEFAULT_DATA since the profile was created.
local function reconcile(data: { [string]: any }, template: { [string]: any })
	for k, v in template do
		if data[k] == nil then
			data[k] = deepCopy(v)
		elseif typeof(v) == "table" and typeof(data[k]) == "table" and next(v) ~= nil then
			reconcile(data[k], v)
		end
	end
end

local function keyFor(userId: number): string
	return "u_" .. tostring(userId)
end

local function withRetries<T>(label: string, fn: () -> T): (boolean, T?)
	local delay = 1
	for attempt = 1, Config.Data.MaxRetries do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		warn(("[DataService] %s failed (attempt %d): %s"):format(label, attempt, tostring(result)))
		task.wait(delay)
		delay = math.min(delay * 2, 8)
	end
	return false, nil
end

-- Returns: data | nil, status ("ok" | "locked" | "error")
local function loadRecord(userId: number): ({ [string]: any }?, string)
	local s = store :: DataStore
	local status = "ok"
	local loaded: { [string]: any }? = nil
	local ok = withRetries("load " .. userId, function()
		s:UpdateAsync(keyFor(userId), function(record: any)
			record = record or {}
			local lock = record.Lock
			if lock and lock.Id ~= LOCK_ID and os.time() - (lock.Time or 0) < Config.Data.SessionLockSeconds then
				status = "locked"
				return nil -- cancel write
			end
			status = "ok"
			record.Data = record.Data or deepCopy(DEFAULT_DATA)
			record.Lock = { Id = LOCK_ID, Time = os.time() }
			loaded = record.Data
			return record
		end)
		return true
	end)
	if not ok then
		return nil, "error"
	end
	return loaded, status
end

local function saveProfile(player: Player, release: boolean)
	local profile = profiles[player]
	if not profile or not profile.Persistent or not store then
		return
	end
	if profile.Released then
		return
	end
	local data = profile.Data
	data.Stats.PlaySeconds += os.time() - profile.JoinedAt
	profile.JoinedAt = os.time()
	local s = store :: DataStore
	withRetries("save " .. player.UserId, function()
		s:UpdateAsync(keyFor(player.UserId), function(record: any)
			record = record or {}
			local lock = record.Lock
			if lock and lock.Id ~= LOCK_ID then
				warn("[DataService] lost session lock for " .. player.UserId .. "; skipping save")
				return nil
			end
			record.Data = data
			record.Lock = if release then nil else { Id = LOCK_ID, Time = os.time() }
			return record
		end)
		return true
	end)
	if release then
		profile.Released = true
	end
end

local function onPlayerAdded(player: Player)
	local data: { [string]: any }? = nil
	local persistent = store ~= nil

	if store then
		for attempt = 1, 4 do
			local loaded, status = loadRecord(player.UserId)
			if status == "ok" then
				data = loaded
				break
			elseif status == "locked" then
				-- Usually the previous server is still saving after a server hop.
				task.wait(4 * attempt)
			else
				break
			end
			if player.Parent ~= Players then
				return
			end
		end
		if not data then
			player:Kick("Your save is still in use by another server. Please rejoin in a moment.")
			return
		end
	else
		data = deepCopy(DEFAULT_DATA)
	end

	if player.Parent ~= Players then
		-- Left while loading: release the lock we just took.
		profiles[player] = { Data = data :: any, Persistent = persistent, Released = false, JoinedAt = os.time() }
		saveProfile(player, true)
		profiles[player] = nil
		return
	end

	local d = data :: { [string]: any }
	reconcile(d, DEFAULT_DATA)
	local isNew = d.FirstJoin == 0
	if isNew then
		d.FirstJoin = os.time()
	end
	profiles[player] = { Data = d, Persistent = persistent, Released = false, JoinedAt = os.time() }
	DataService.ProfileLoaded:Fire(player, d, isNew)
end

local function onPlayerRemoving(player: Player)
	-- Let services make last changes (e.g. bank eggs of a player who had already escaped) before saving.
	for _, hook in DataService.ReleaseHooks do
		local ok, err = pcall(hook, player)
		if not ok then
			warn("[DataService] release hook error: " .. tostring(err))
		end
	end
	saveProfile(player, true)
	profiles[player] = nil
end

function DataService.Get(player: Player): { [string]: any }?
	local p = profiles[player]
	return p and p.Data
end

-- Yields until the profile is loaded (or the player leaves / timeout).
function DataService.Wait(player: Player, timeout: number?): { [string]: any }?
	local deadline = os.clock() + (timeout or 30)
	while not profiles[player] and player.Parent == Players and os.clock() < deadline do
		task.wait(0.1)
	end
	return DataService.Get(player)
end

-- Services call this after mutating data so listeners (HUD sync, leaderstats) update.
function DataService.MarkChanged(player: Player)
	local data = DataService.Get(player)
	if data then
		DataService.ProfileChanged:Fire(player, data)
	end
end

function DataService.Init()
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(Config.Data.StoreName)
	end)
	if ok then
		store = result
	else
		warn("[DataService] DataStores unavailable; profiles will NOT be saved. " .. tostring(result))
	end
	if RunService:IsStudio() and store then
		-- In Studio, a failed request means "Enable Studio Access to API Services" is off.
		local probeOk = pcall(function()
			(store :: DataStore):GetAsync("__probe")
		end)
		if not probeOk then
			warn("[DataService] Studio API access is off; running without saving.")
			store = nil
		end
	end

	task.spawn(function()
		while true do
			task.wait(Config.Data.AutosaveSeconds)
			for player in profiles do
				task.spawn(saveProfile, player, false)
			end
		end
	end)

	game:BindToClose(function()
		local pending = 0
		for player in profiles do
			pending += 1
			task.spawn(function()
				saveProfile(player, true)
				pending -= 1
			end)
		end
		local deadline = os.clock() + 25
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

-- Called after every service's Init, so no ProfileLoaded fires before listeners connect.
function DataService.Start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
end

return DataService
