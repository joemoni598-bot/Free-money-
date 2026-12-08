--!strict
-- ShopController: the Money Makers shop and Go Platinum.
-- Prices and income are shown up front and are fixed. Nothing here is random.
-- The server re-checks every purchase (price, balance, max owned).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Theme = require(script.Parent.Parent.UI.Theme)
local HudController = require(script.Parent.HudController)

local ShopController = {}

local C = Theme.Colors
local R = Config.Rich
local sym = Config.Currency.Symbol
local abbreviate = HudController.Abbreviate

type Row = { Owned: TextLabel, Buy: TextButton, Gen: { [string]: any } }

local gui: ScreenGui
local rows: { Row } = {}
local platinumInfo: TextLabel
local platinumButton: TextButton

local function refresh(snapshot: { [string]: any }?)
	if not snapshot or not gui.Enabled then
		return
	end
	local owned = snapshot.Generators or {}
	local glow = snapshot.Glow or 0
	local multiplier = 1 + (snapshot.Rebirths or 0) * R.RebirthIncomeBonus
	for _, row in rows do
		local n = owned[row.Gen.Id] or 0
		row.Owned.Text = ("Owned %d · +%s/s each"):format(n, abbreviate(row.Gen.Income * multiplier))
		if n >= R.MaxPerGenerator then
			row.Buy.Text = "MAXED"
			row.Buy.BackgroundColor3 = C.Muted
		else
			local cost = R.CostOf(row.Gen, n)
			row.Buy.Text = sym .. " " .. abbreviate(cost)
			row.Buy.BackgroundColor3 = if glow >= cost then C.Good else C.PanelLight
			row.Buy.TextColor3 = if glow >= cost then C.Void else C.Muted
		end
	end
	local cost = snapshot.RebirthCost or R.RebirthCost(0)
	platinumInfo.Text = ("Reset your Glow and money makers for +%d%% income forever. Platinum %d → %d"):format(
		math.floor(R.RebirthIncomeBonus * 100),
		snapshot.Rebirths or 0,
		(snapshot.Rebirths or 0) + 1
	)
	platinumButton.Text = "GO PLATINUM · " .. sym .. " " .. abbreviate(cost)
	platinumButton.BackgroundColor3 = if glow >= cost then C.Blue else C.PanelLight
end

local function build()
	local _, _, content = Theme.modal("Shop", "MONEY MAKERS", 1.2)
	gui = content:FindFirstAncestorOfClass("ScreenGui") :: ScreenGui

	local list = Theme.make("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 0.76),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.Purple,
		Parent = content,
	}, {
		Theme.make("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
	})

	local buyRemote = Remotes.Get("BuyGenerator") :: RemoteEvent
	for i, gen in R.Generators do
		local row = Theme.make("Frame", {
			LayoutOrder = i,
			BackgroundColor3 = C.Panel,
			Size = UDim2.new(1, -10, 0, 70),
			Parent = list,
		}, { Theme.corner(0.2), Theme.stroke(gen.Color, 1.5) })
		local swatch = Theme.make("Frame", {
			BackgroundColor3 = gen.Color,
			Position = UDim2.new(0, 10, 0.15, 0),
			Size = UDim2.new(0, 49, 0.7, 0),
			Parent = row,
		}, { Theme.corner(0.3) })
		Theme.make("UIAspectRatioConstraint", { AspectRatio = 1, Parent = swatch })
		local name = Theme.label({
			Font = Theme.FontBold,
			TextXAlignment = Enum.TextXAlignment.Left,
			Position = UDim2.new(0, 72, 0.1, 0),
			Size = UDim2.new(0.55, -72, 0.45, 0),
			Text = gen.Name,
			Parent = row,
		})
		Theme.textMax(24).Parent = name
		local owned = Theme.label({
			TextColor3 = C.Muted,
			TextXAlignment = Enum.TextXAlignment.Left,
			Position = UDim2.new(0, 72, 0.55, 0),
			Size = UDim2.new(0.55, -72, 0.35, 0),
			Text = "",
			Parent = row,
		})
		Theme.textMax(18).Parent = owned
		local buy = Theme.button({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.new(0.32, 0, 0.75, 0),
			Accent = C.Good,
			Text = "",
			Parent = row,
		}, function()
			buyRemote:FireServer(gen.Id)
		end)
		Theme.textMax(24).Parent = buy
		table.insert(rows, { Owned = owned, Buy = buy, Gen = gen })
	end

	-- Go Platinum
	local plat = Theme.make("Frame", {
		BackgroundColor3 = C.Panel,
		Position = UDim2.fromScale(0, 0.79),
		Size = UDim2.fromScale(1, 0.21),
		Parent = content,
	}, { Theme.corner(0.15), Theme.stroke(C.Blue, 2) })
	platinumInfo = Theme.label({
		TextColor3 = C.White,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0.03, 0.1),
		Size = UDim2.fromScale(0.52, 0.8),
		TextWrapped = true,
		Text = "",
		Parent = plat,
	})
	Theme.textMax(18).Parent = platinumInfo
	local platRemote = Remotes.Get("GoPlatinum") :: RemoteEvent
	platinumButton = Theme.button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(0.97, 0.5),
		Size = UDim2.fromScale(0.4, 0.7),
		Accent = C.Blue,
		Text = "GO PLATINUM",
		Parent = plat,
	}, function()
		platRemote:FireServer()
	end)
	Theme.textMax(22).Parent = platinumButton

	gui:GetPropertyChangedSignal("Enabled"):Connect(function()
		refresh(HudController.Snapshot)
	end)
end

function ShopController.Init()
	build()
	HudController.Changed:Connect(refresh)
	HudController.AddButton("SHOP", C.Purple, 2, function()
		gui.Enabled = not gui.Enabled
	end)
end

return ShopController
