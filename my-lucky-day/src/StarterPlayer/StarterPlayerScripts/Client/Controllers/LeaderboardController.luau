--!strict
-- LeaderboardController: tabbed leaderboards (Richest, Reel Rush weekly/all-time, Friends, Level).
-- The server reads cached pages, so switching tabs is cheap and can't drain DataStore budget.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Theme = require(script.Parent.Parent.UI.Theme)
local HudController = require(script.Parent.HudController)

local LeaderboardController = {}

local C = Theme.Colors

local TABS = {
	{ Kind = "rich", Label = "Richest" },
	{ Kind = "weekly", Label = "Reel Rush Week" },
	{ Kind = "global", Label = "Reel Rush All-Time" },
	{ Kind = "friends", Label = "Friends" },
	{ Kind = "level", Label = "Reputation" },
}

local gui: ScreenGui
local list: ScrollingFrame
local status: TextLabel
local tabButtons: { [string]: TextButton } = {}
local current = "rich"
local requestId = 0

local function clearRows()
	for _, child in list:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
end

local function load(kind: string)
	current = kind
	for k, b in tabButtons do
		b.BackgroundColor3 = if k == kind then C.Purple else C.PanelLight
	end
	requestId += 1
	local myId = requestId
	clearRows()
	status.Text = "Loading…"
	status.Visible = true
	task.spawn(function()
		local remote = Remotes.Get("GetLeaderboard") :: RemoteFunction
		local ok, entries = pcall(remote.InvokeServer, remote, kind)
		if myId ~= requestId then
			return -- the player switched tabs meanwhile
		end
		if not ok or typeof(entries) ~= "table" then
			status.Text = "Leaderboard unavailable right now."
			return
		end
		if #entries == 0 then
			status.Text = if kind == "friends" then "None of your friends are on the board yet!" else "No scores yet. Be the first!"
			return
		end
		status.Visible = false
		for i, e in entries do
			local isMe = e.UserId == Players.LocalPlayer.UserId
			local row = Theme.make("Frame", {
				LayoutOrder = i,
				BackgroundColor3 = if isMe then C.PanelLight else C.Panel,
				Size = UDim2.new(1, -10, 0, 44),
				Parent = list,
			}, { Theme.corner(0.25) })
			local rankColor = if e.Rank == 1 then C.Gold elseif e.Rank <= 3 then C.Blue else C.Muted
			Theme.label({
				Font = Theme.FontBold,
				TextColor3 = rankColor,
				Position = UDim2.fromScale(0.02, 0.15),
				Size = UDim2.fromScale(0.12, 0.7),
				Text = "#" .. e.Rank,
				Parent = row,
			})
			Theme.label({
				TextXAlignment = Enum.TextXAlignment.Left,
				Position = UDim2.fromScale(0.16, 0.15),
				Size = UDim2.fromScale(0.5, 0.7),
				Text = e.Name,
				Parent = row,
			})
			Theme.label({
				Font = Theme.FontBold,
				TextColor3 = C.Gold,
				TextXAlignment = Enum.TextXAlignment.Right,
				Position = UDim2.fromScale(0.66, 0.15),
				Size = UDim2.fromScale(0.31, 0.7),
				Text = HudController.Abbreviate(e.Value),
				Parent = row,
			})
		end
	end)
end

local function build()
	local _, _, content = Theme.modal("Leaderboards", "LEADERBOARDS", 1.1)
	gui = content:FindFirstAncestorOfClass("ScreenGui") :: ScreenGui

	local tabs = Theme.make("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0.1),
		Parent = content,
	}, {
		Theme.make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0.01, 0),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for i, tab in TABS do
		local b = Theme.button({
			LayoutOrder = i,
			Size = UDim2.fromScale(0.19, 1),
			Accent = C.PanelLight,
			Text = tab.Label,
			Parent = tabs,
		}, function()
			load(tab.Kind)
		end)
		Theme.textMax(16).Parent = b
		tabButtons[tab.Kind] = b
	end

	list = Theme.make("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromScale(0, 0.13),
		Size = UDim2.fromScale(1, 0.87),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.Purple,
		Parent = content,
	}, {
		Theme.make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	status = Theme.label({
		TextColor3 = C.Muted,
		Position = UDim2.fromScale(0.1, 0.4),
		Size = UDim2.fromScale(0.8, 0.08),
		Text = "",
		Parent = content,
	})
end

function LeaderboardController.Init()
	build()
	HudController.AddButton("BOARDS", C.Blue, 3, function()
		gui.Enabled = not gui.Enabled
		if gui.Enabled then
			load(current)
		end
	end)
end

return LeaderboardController
