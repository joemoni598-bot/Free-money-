--!strict
-- LeaderboardService: global, weekly, friends and level leaderboards.
--
-- * Scores are written only by the server (from ReelRushService), never from client input.
-- * Writes are batched: each player's best is queued and flushed every 30 s and on leave,
--   to stay well inside DataStore budgets.
-- * Top pages are cached and refreshed every Config.Leaderboards.RefreshSeconds. Every request
--   reads the cache, so spamming the remote can't run up the request budget.
-- * "Friends" filters the global top list to the requester's friends, plus themselves.
-- * Physical boards: any BasePart tagged "LeaderboardBoard" with a string attribute
--   Kind = "global" | "weekly" | "level" | "rich" gets a live SurfaceGui.

local CollectionService = game:GetService("CollectionService")
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

local DataService = require(script.Parent.DataService)
local RemoteGuard = require(script.Parent.RemoteGuard)

local LeaderboardService = {}

export type Entry = { Rank: number, UserId: number, Name: string, Value: number }

local BOARD_TAG = "LeaderboardBoard"
local FLUSH_SECONDS = 30

local stores: { [string]: OrderedDataStore } = {}
local cache: { [string]: { Entry } } = { global = {}, weekly = {}, level = {}, rich = {} }
local pendingScores: { [number]: number } = {} -- userId -> best this flush window
local pendingLevels: { [number]: number } = {}
local pendingRich: { [number]: number } = {}
local nameCache: { [number]: string } = {}
local friendCache: { [Player]: { [number]: boolean } } = {}
local available = true

-- Monday-based week index since the Unix epoch (the epoch was a Thursday, so shift by 3 days).
function LeaderboardService.WeekKey(): string
	local days = math.floor(os.time() / 86400)
	return tostring(math.floor((days + 3) / 7))
end

local function getStore(kind: string): OrderedDataStore?
	if not available then
		return nil
	end
	local name = if kind == "global"
		then Config.Leaderboards.GlobalStore
		elseif kind == "weekly" then Config.Leaderboards.WeeklyStorePrefix .. LeaderboardService.WeekKey()
		elseif kind == "rich" then Config.Leaderboards.RichStore
		else Config.Leaderboards.LevelStore
	local existing = stores[name]
	if existing then
		return existing
	end
	local ok, store = pcall(DataStoreService.GetOrderedDataStore, DataStoreService, name)
	if not ok then
		available = false
		warn("[LeaderboardService] ordered stores unavailable: " .. tostring(store))
		return nil
	end
	stores[name] = store
	return store
end

local function nameFor(userId: number): string
	local cached = nameCache[userId]
	if cached then
		return cached
	end
	local p = Players:GetPlayerByUserId(userId)
	if p then
		nameCache[userId] = p.DisplayName
		return p.DisplayName
	end
	local ok, name = pcall(Players.GetNameFromUserIdAsync, Players, userId)
	local result = if ok and name then name else ("Player " .. userId)
	nameCache[userId] = result
	return result
end

local function writeBest(kind: string, userId: number, value: number)
	local store = getStore(kind)
	if not store then
		return
	end
	pcall(function()
		store:UpdateAsync(tostring(userId), function(old: number?)
			if old and old >= value then
				return nil
			end
			return math.floor(value)
		end)
	end)
end

local function flush()
	local scores, levels, rich = pendingScores, pendingLevels, pendingRich
	pendingScores, pendingLevels, pendingRich = {}, {}, {}
	for userId, earned in rich do
		writeBest("rich", userId, earned)
	end
	for userId, score in scores do
		writeBest("global", userId, score)
		writeBest("weekly", userId, score)
	end
	for userId, level in levels do
		writeBest("level", userId, level)
	end
end

local function refresh(kind: string)
	local store = getStore(kind)
	if not store then
		return
	end
	local ok, pages = pcall(store.GetSortedAsync, store, false, Config.Leaderboards.PageSize)
	if not ok then
		warn("[LeaderboardService] refresh " .. kind .. " failed: " .. tostring(pages))
		return
	end
	local entries: { Entry } = {}
	for i, item in (pages :: DataStorePages):GetCurrentPage() do
		local userId = tonumber(item.key)
		if userId then
			table.insert(entries, { Rank = i, UserId = userId, Name = nameFor(userId), Value = item.value })
		end
	end
	cache[kind] = entries
end

--------------------------------------------------------------------------------
-- Physical boards
--------------------------------------------------------------------------------
local BOARD_TITLES = {
	global = "REEL RUSH · ALL-TIME",
	weekly = "REEL RUSH · THIS WEEK",
	level = "TOP REPUTATION",
	rich = "RICHEST IN THE LOUNGE ✦",
}

local function renderBoard(part: BasePart)
	local kind = part:GetAttribute("Kind")
	if typeof(kind) ~= "string" or not cache[kind] then
		return
	end
	local gui = part:FindFirstChild("BoardGui") :: SurfaceGui?
	if not gui then
		local g = Instance.new("SurfaceGui")
		g.Name = "BoardGui"
		g.Face = Enum.NormalId.Front
		g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		g.PixelsPerStud = 40
		g.LightInfluence = 0
		g.Brightness = 1.5
		g.Parent = part

		local bg = Instance.new("Frame")
		bg.Name = "Bg"
		bg.Size = UDim2.fromScale(1, 1)
		bg.BackgroundColor3 = Config.Colors.Void
		bg.Parent = g
		local grad = Instance.new("UIGradient")
		grad.Color = ColorSequence.new(Config.Colors.Panel, Config.Colors.Void)
		grad.Rotation = 90
		grad.Parent = bg

		local title = Instance.new("TextLabel")
		title.Name = "Title"
		title.Size = UDim2.fromScale(1, 0.14)
		title.BackgroundTransparency = 1
		title.Font = Enum.Font.GothamBlack
		title.TextScaled = true
		title.TextColor3 = Config.Colors.Gold
		title.Text = BOARD_TITLES[kind] or kind
		title.Parent = bg

		local list = Instance.new("Frame")
		list.Name = "List"
		list.Position = UDim2.fromScale(0.05, 0.16)
		list.Size = UDim2.fromScale(0.9, 0.82)
		list.BackgroundTransparency = 1
		list.Parent = bg
		local layout = Instance.new("UIListLayout")
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Padding = UDim.new(0.01, 0)
		layout.Parent = list
		gui = g
	end

	local bg = (gui :: SurfaceGui):FindFirstChild("Bg") :: Frame
	local list = bg:FindFirstChild("List") :: Frame
	for _, child in list:GetChildren() do
		if child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	for i = 1, 10 do
		local e = cache[kind][i]
		local row = Instance.new("TextLabel")
		row.LayoutOrder = i
		row.Size = UDim2.fromScale(1, 0.09)
		row.BackgroundTransparency = 1
		row.Font = Enum.Font.GothamMedium
		row.TextScaled = true
		row.TextXAlignment = Enum.TextXAlignment.Left
		row.TextColor3 = if i == 1 then Config.Colors.Gold elseif i <= 3 then Config.Colors.Blue else Config.Colors.White
		row.Text = if e then ("%d.  %s  —  %s"):format(i, e.Name, tostring(e.Value)) else ("%d.  —"):format(i)
		row.Parent = list
	end
end

local function renderAllBoards()
	for _, part in CollectionService:GetTagged(BOARD_TAG) do
		if part:IsA("BasePart") then
			renderBoard(part)
		end
	end
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

-- Server-only: record a finished Reel Rush score.
function LeaderboardService.SubmitReelRush(player: Player, score: number)
	if score <= 0 then
		return
	end
	local uid = player.UserId
	pendingScores[uid] = math.max(pendingScores[uid] or 0, score)
end

local function isFriend(player: Player, userId: number): boolean
	if userId == player.UserId then
		return true
	end
	local fc = friendCache[player]
	if not fc then
		fc = {}
		friendCache[player] = fc
	end
	local known = fc[userId]
	if known ~= nil then
		return known
	end
	local ok, result = pcall(player.IsFriendsWith, player, userId)
	fc[userId] = ok and result == true
	return fc[userId]
end

function LeaderboardService.Get(player: Player, kind: string): { Entry }
	if kind == "friends" then
		local out: { Entry } = {}
		for _, e in cache.global do
			if isFriend(player, e.UserId) then
				table.insert(out, { Rank = #out + 1, UserId = e.UserId, Name = e.Name, Value = e.Value })
			end
		end
		return out
	end
	return cache[kind] or {}
end

function LeaderboardService.Init()
	RemoteGuard.OnInvoke("GetLeaderboard", LeaderboardService.Get)

	DataService.ProfileChanged:Connect(function(player: Player, data)
		pendingLevels[player.UserId] = data.Level
		pendingRich[player.UserId] = math.floor(data.TotalEarned or 0)
	end)

	Players.PlayerRemoving:Connect(function(player)
		friendCache[player] = nil
		local uid = player.UserId
		local score, level, earned = pendingScores[uid], pendingLevels[uid], pendingRich[uid]
		pendingScores[uid], pendingLevels[uid], pendingRich[uid] = nil, nil, nil
		task.spawn(function()
			if earned then
				writeBest("rich", uid, earned)
			end
			if score then
				writeBest("global", uid, score)
				writeBest("weekly", uid, score)
			end
			if level then
				writeBest("level", uid, level)
			end
		end)
	end)

	CollectionService:GetInstanceAddedSignal(BOARD_TAG):Connect(function(inst)
		if inst:IsA("BasePart") then
			renderBoard(inst)
		end
	end)

	task.spawn(function()
		while true do
			task.wait(FLUSH_SECONDS)
			flush()
		end
	end)

	task.spawn(function()
		while true do
			for _, kind in { "global", "weekly", "level", "rich" } do
				refresh(kind)
			end
			renderAllBoards()
			task.wait(Config.Leaderboards.RefreshSeconds)
		end
	end)

	game:BindToClose(flush)
end

return LeaderboardService
