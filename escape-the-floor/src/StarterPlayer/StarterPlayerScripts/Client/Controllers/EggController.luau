--!strict
-- EggController: the client side of eggs. It only DISPLAYS; the server decides everything.
--   * Carry bar: one slot per carry capacity, filled with the colour of each egg on your back,
--     plus how much the weight is slowing you down.
--   * DROP button / G key: asks the server to drop your top egg (only works out on a floor).
--   * EGGS button: every egg type, its weight, and its exact spawn chance at each depth band.
--     These are the same numbers the server rolls with (Shared/Eggs).
--   * Toasts when you pick up, lose or bank eggs.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local Eggs = require(ReplicatedStorage.Shared.Eggs)
local Format = require(ReplicatedStorage.Shared.Format)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Theme = require(script.Parent.Parent.UI.Theme)
local HudController = require(script.Parent.HudController)

local EggController = {}

local C = Theme.Colors

local carryFrame: Frame
local slotHolder: Frame
local carryLabel: TextLabel
local dropButton: TextButton
local oddsGui: ScreenGui
local oddsList: ScrollingFrame
local oddsTitle: TextLabel
local shelfLabel: TextLabel
local bandButtons: { TextButton } = {}

local state = { Eggs = {} :: { string }, Capacity = 2, Penalty = 0, CanDrop = false }
local shownBand = 1

local BAND_NAMES = { "FLOORS 1–4", "FLOORS 5–9", "FLOORS 10–14", "FLOORS 15+", "HIDDEN, 15+" }

--------------------------------------------------------------------------------
-- Carry bar
--------------------------------------------------------------------------------
local function renderCarry()
	for _, child in slotHolder:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	for i = 1, state.Capacity do
		local id = state.Eggs[i]
		local t = id and Eggs.Get(id)
		local slot = Theme.make("Frame", {
			Name = "Slot" .. i,
			LayoutOrder = i,
			Size = UDim2.fromScale(0.9, 0.9),
			BackgroundColor3 = if t then t.Color else C.Night,
			BackgroundTransparency = if t then 0 else 0.4,
			Parent = slotHolder,
		}, {
			Theme.corner(0.5),
			Theme.stroke(if t then Config.Rarities[t.Rarity].Color else C.Muted, 2),
			Theme.make("UIAspectRatioConstraint", { AspectRatio = 0.8 }),
		})
		if t and t.Rarity >= 4 then
			Theme.gradient(t.Color, Color3.new(1, 1, 1), 90).Parent = slot
		end
	end
	local n = #state.Eggs
	carryFrame.Visible = n > 0 or state.CanDrop
	if n == 0 then
		carryLabel.Text = ("EGGS 0/%d"):format(state.Capacity)
	else
		carryLabel.Text = ("EGGS %d/%d · SPEED −%s"):format(n, state.Capacity, Format.Short(math.floor(state.Penalty * 10) / 10))
	end
	carryLabel.TextColor3 = if n >= state.Capacity then C.Danger else C.White
	dropButton.Visible = state.CanDrop and n > 0
end

local function drop()
	if state.CanDrop and #state.Eggs > 0 then
		(Remotes.Get("DropEgg") :: RemoteEvent):FireServer()
	end
end

--------------------------------------------------------------------------------
-- Odds panel
--------------------------------------------------------------------------------
local function renderOdds()
	for _, child in oddsList:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	oddsTitle.Text = "SPAWN CHANCE · " .. BAND_NAMES[shownBand]
	for i, b in bandButtons do
		b.BackgroundColor3 = if i == shownBand then C.Clover else C.Panel
	end
	local snapshot = HudController.Snapshot or {}
	local shelf = snapshot.ShelfEggs or {}
	for i, entry in Eggs.Odds(shownBand) do
		local t = entry.Type
		local rarity = Config.Rarities[t.Rarity]
		local row = Theme.make("Frame", {
			LayoutOrder = i,
			Size = UDim2.new(1, -8, 0, 46),
			BackgroundColor3 = C.Panel,
			BackgroundTransparency = if entry.Chance > 0 then 0.1 else 0.6,
			Parent = oddsList,
		}, { Theme.corner(0.25) })
		Theme.make("Frame", {
			Position = UDim2.fromScale(0.02, 0.15),
			Size = UDim2.fromScale(0.05, 0.7),
			BackgroundColor3 = t.Color,
			Parent = row,
		}, { Theme.corner(0.5), Theme.stroke(rarity.Color, 1.5) })
		Theme.label({
			Font = Theme.FontBold,
			TextColor3 = rarity.Color,
			TextXAlignment = Enum.TextXAlignment.Left,
			Position = UDim2.fromScale(0.1, 0.1),
			Size = UDim2.fromScale(0.42, 0.8),
			Text = ("%s  ·  %s"):format(t.Name, rarity.Name),
			Parent = row,
		})
		Theme.label({
			TextColor3 = C.Muted,
			Position = UDim2.fromScale(0.53, 0.2),
			Size = UDim2.fromScale(0.2, 0.6),
			Text = ("weight %s · own %d"):format(tostring(t.Weight), shelf[t.Id] or 0),
			Parent = row,
		})
		Theme.label({
			Font = Theme.FontBold,
			TextColor3 = if entry.Chance > 0 then C.White else C.Muted,
			TextXAlignment = Enum.TextXAlignment.Right,
			Position = UDim2.fromScale(0.75, 0.1),
			Size = UDim2.fromScale(0.22, 0.8),
			Text = if entry.Chance > 0 then Eggs.FormatChance(entry.Chance) else "—",
			Parent = row,
		})
	end
	shelfLabel.Text = ("Your Egg Shelf: %d/%d  ·  Hidden eggs (dim, off the main path) roll one band deeper.  ·  Eggs can never be bought.")
		:format(snapshot.ShelfCount or 0, snapshot.ShelfCapacity or Config.Eggs.ShelfCapacity)
end

local function buildOdds()
	local gui, _panel, content = Theme.modal("EggOdds", "EGG ODDS", 1.2)
	oddsGui = gui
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
	for band = 1, Eggs.MaxBand do
		local b = Theme.button({
			Text = BAND_NAMES[band],
			Accent = C.Panel,
			LayoutOrder = band,
			Size = UDim2.fromScale(0.19, 1),
			Parent = tabs,
		}, function()
			shownBand = band
			renderOdds()
		end)
		Theme.textMax(18).Parent = b
		bandButtons[band] = b
	end
	oddsTitle = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Brass,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0, 0.12),
		Size = UDim2.fromScale(1, 0.07),
		Parent = content,
	})
	Theme.textMax(26).Parent = oddsTitle
	oddsList = Theme.make("ScrollingFrame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromScale(0, 0.21),
		Size = UDim2.fromScale(1, 0.66),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 6,
		Parent = content,
	}, {
		Theme.make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
	})
	shelfLabel = Theme.label({
		TextColor3 = C.Muted,
		Position = UDim2.fromScale(0, 0.89),
		Size = UDim2.fromScale(1, 0.1),
		TextWrapped = true,
		Parent = content,
	})
	Theme.textMax(18).Parent = shelfLabel
end

--------------------------------------------------------------------------------
-- Build + events
--------------------------------------------------------------------------------
local function build()
	local hud = HudController.GetGui()
	carryFrame = Theme.panel({
		Name = "CarryBar",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 12, 0.84, 0),
		Size = UDim2.fromScale(0.26, 0.11),
		Visible = false,
		Parent = hud,
	})
	Theme.make("UISizeConstraint", { MaxSize = Vector2.new(360, 110), MinSize = Vector2.new(190, 64), Parent = carryFrame })
	carryLabel = Theme.label({
		Font = Theme.FontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0.05, 0.05),
		Size = UDim2.fromScale(0.9, 0.32),
		Parent = carryFrame,
	})
	Theme.textMax(22).Parent = carryLabel
	slotHolder = Theme.make("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.05, 0.4),
		Size = UDim2.fromScale(0.9, 0.55),
		Parent = carryFrame,
	}, {
		Theme.make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
			VerticalAlignment = Enum.VerticalAlignment.Center,
		}),
	})

	HudController.AddButton("EGGS", C.Brass, 2, function()
		renderOdds()
		oddsGui.Enabled = not oddsGui.Enabled
	end)
	dropButton = HudController.AddButton("DROP (G)", C.Bad, 3, drop)
	dropButton.Visible = false
	buildOdds()
	renderCarry()
end

local function onEggEvent(kind: string, data: { [string]: any })
	if kind == "carry" then
		state.Eggs = data.Eggs or {}
		state.Capacity = data.Capacity or state.Capacity
		state.Penalty = data.Penalty or 0
		state.CanDrop = data.CanDrop == true
		renderCarry()
	elseif kind == "picked" then
		local t = Eggs.Get(data.Type)
		if t then
			local rarity = Config.Rarities[t.Rarity].Name
			HudController.Toast(("Picked up %s (%s)! Get it home safely."):format(t.Name, rarity), if t.Rarity >= 4 then "rare" else "good")
		end
	elseif kind == "lost" then
		HudController.Toast(("You dropped %d egg%s!"):format(data.Count, if data.Count == 1 then "" else "s"), "error")
	elseif kind == "banked" then
		if (data.Count or 0) > 0 then
			HudController.Toast(("🥚 %d egg%s secured on your Egg Shelf!"):format(data.Count, if data.Count == 1 then "" else "s"), "good")
		end
		if (data.Sold or 0) > 0 then
			HudController.Toast(
				("Egg Shelf full! Sold %d egg%s for %s%s."):format(
					data.Sold,
					if data.Sold == 1 then "" else "s",
					Config.Currency.Symbol,
					Format.Commas(data.SoldCash or 0)
				),
				"warning"
			)
		end
		Theme.play("LevelUp")
	end
end

function EggController.Init()
	build();
	(Remotes.Get("EggEvent") :: RemoteEvent).OnClientEvent:Connect(onEggEvent)
	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.G then
			drop()
		end
	end)
	HudController.Changed:Connect(function()
		if oddsGui.Enabled then
			renderOdds()
		end
	end)
end

return EggController
