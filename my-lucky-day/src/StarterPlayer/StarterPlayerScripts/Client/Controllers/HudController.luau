--!strict
-- HudController: level badge, reputation title, XP bar, Glow balance and toast notifications.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Signal = require(ReplicatedStorage.Shared.Signal)
local Theme = require(script.Parent.Parent.UI.Theme)

local HudController = {}

-- Latest server snapshot, readable by other controllers (Shop, etc.).
HudController.Snapshot = nil :: { [string]: any }?
HudController.Changed = Signal.new() -- (snapshot)

local C = Theme.Colors
local gui: ScreenGui
local levelLabel: TextLabel
local titleLabel: TextLabel
local xpFill: Frame
local xpText: TextLabel
local glowLabel: TextLabel
local incomeLabel: TextLabel
local buttonBar: Frame
local toastHolder: Frame
local lastGlow: number? = nil

local function formatNumber(n: number): string
	local s = tostring(math.floor(n))
	local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if formatted:sub(1, 1) == "," then
		formatted = formatted:sub(2)
	end
	return formatted
end

function HudController.Abbreviate(n: number): string
	local units = { "", "K", "M", "B", "T" }
	local i = 1
	while n >= 1000 and i < #units do
		n /= 1000
		i += 1
	end
	if i == 1 then
		return formatNumber(n)
	end
	return (if n < 10 then "%.2f" elseif n < 100 then "%.1f" else "%.0f"):format(n) .. units[i]
end
HudController.Format = formatNumber

local function build()
	gui = Theme.screenGui("HUD", 1)

	-- Profile card (top-left)
	local card = Theme.panel({
		Name = "ProfileCard",
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.new(0.01, 0, 0.02, 0),
		Size = UDim2.fromScale(0.24, 0.1),
		Parent = gui,
	})
	Theme.make("UIAspectRatioConstraint", { AspectRatio = 3.6, Parent = card })
	Theme.make("UISizeConstraint", { MinSize = Vector2.new(200, 56), MaxSize = Vector2.new(380, 106), Parent = card })

	local badge = Theme.make("Frame", {
		Name = "Badge",
		BackgroundColor3 = C.Purple,
		Position = UDim2.fromScale(0.03, 0.1),
		Size = UDim2.fromScale(0.22, 0.8),
		Parent = card,
	}, { Theme.corner(1), Theme.stroke(C.Gold, 2) })
	Theme.make("UIAspectRatioConstraint", { AspectRatio = 1, Parent = badge })
	levelLabel = Theme.label({
		Font = Theme.FontBold,
		Size = UDim2.fromScale(0.8, 0.8),
		Position = UDim2.fromScale(0.1, 0.1),
		Text = "1",
		Parent = badge,
	})

	titleLabel = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Gold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromScale(0.3, 0.12),
		Size = UDim2.fromScale(0.66, 0.36),
		Text = "Newcomer",
		Parent = card,
	})

	local bar = Theme.make("Frame", {
		Name = "XpBar",
		BackgroundColor3 = C.Void,
		Position = UDim2.fromScale(0.3, 0.58),
		Size = UDim2.fromScale(0.64, 0.26),
		Parent = card,
	}, { Theme.corner(1) })
	xpFill = Theme.make("Frame", {
		Name = "Fill",
		BackgroundColor3 = Color3.new(1, 1, 1),
		Size = UDim2.fromScale(0, 1),
		Parent = bar,
	}, { Theme.corner(1), Theme.gradient(C.Purple, C.Blue, 0) })
	xpText = Theme.label({
		Size = UDim2.fromScale(1, 1),
		Text = "0 / 100 XP",
		ZIndex = 2,
		Parent = bar,
	})

	-- Glow pill (top-right, below the Roblox menu buttons)
	local pill = Theme.make("Frame", {
		Name = "GlowPill",
		AnchorPoint = Vector2.new(1, 0),
		BackgroundColor3 = Color3.new(1, 1, 1),
		Position = UDim2.new(0.99, 0, 0.02, 0),
		Size = UDim2.fromScale(0.16, 0.06),
		Parent = gui,
	}, { Theme.corner(1), Theme.stroke(C.Gold, 2), Theme.gradient(C.PanelLight, C.Void, 90) })
	Theme.make("UISizeConstraint", { MinSize = Vector2.new(120, 36), MaxSize = Vector2.new(260, 60), Parent = pill })
	glowLabel = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Gold,
		Size = UDim2.fromScale(0.9, 0.8),
		Position = UDim2.fromScale(0.05, 0.1),
		Text = Config.Currency.Symbol .. " 0",
		Parent = pill,
	})

	incomeLabel = Theme.label({
		Name = "Income",
		AnchorPoint = Vector2.new(1, 0),
		Font = Theme.FontBold,
		TextColor3 = C.Good,
		Position = UDim2.new(0.99, 0, 0.085, 0),
		Size = UDim2.fromScale(0.16, 0.035),
		Text = "+0 / sec",
		Parent = gui,
	})
	Theme.textMax(22).Parent = incomeLabel

	-- Bottom-center action bar. Other controllers add buttons with HudController.AddButton.
	buttonBar = Theme.make("Frame", {
		Name = "ActionBar",
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.5, 0.97),
		Size = UDim2.fromScale(0.6, 0.09),
		Parent = gui,
	}, {
		Theme.make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0.015, 0),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		Theme.make("UISizeConstraint", { MinSize = Vector2.new(300, 52), MaxSize = Vector2.new(760, 84) }),
	})

	-- Toasts (top-center)
	toastHolder = Theme.make("Frame", {
		Name = "Toasts",
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.5, 0.12),
		Size = UDim2.fromScale(0.5, 0.3),
		Parent = gui,
	}, {
		Theme.make("UIListLayout", {
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Padding = UDim.new(0.02, 0),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
end

local function apply(snapshot: { [string]: any }?)
	if not snapshot then
		return
	end
	HudController.Snapshot = snapshot
	HudController.Changed:Fire(snapshot)
	incomeLabel.Text = ("+%s %s / sec"):format(Config.Currency.Symbol, HudController.Abbreviate(snapshot.Income or 0))
	levelLabel.Text = tostring(snapshot.Level)
	titleLabel.Text = (if snapshot.IsVip then "♛ " else "") .. (snapshot.RichTitle or snapshot.Title)
	local pct = math.clamp(snapshot.Xp / math.max(1, snapshot.XpToNext), 0, 1)
	TweenService:Create(xpFill, TweenInfo.new(0.4, Enum.EasingStyle.Quart), { Size = UDim2.fromScale(pct, 1) }):Play()
	xpText.Text = ("%s / %s XP"):format(formatNumber(snapshot.Xp), formatNumber(snapshot.XpToNext))

	local glow = snapshot.Glow :: number
	if lastGlow and glow ~= lastGlow then
		-- Count up for a satisfying change.
		local from = lastGlow
		local value = Instance.new("NumberValue")
		value.Value = from
		value.Changed:Connect(function(v)
			glowLabel.Text = Config.Currency.Symbol .. " " .. HudController.Abbreviate(v)
		end)
		local tween = TweenService:Create(value, TweenInfo.new(0.6, Enum.EasingStyle.Quad), { Value = glow })
		tween.Completed:Connect(function()
			value:Destroy()
		end)
		tween:Play()
	else
		glowLabel.Text = Config.Currency.Symbol .. " " .. HudController.Abbreviate(glow)
	end
	lastGlow = glow
end

local TOAST_COLORS = {
	info = C.Blue,
	levelup = C.Gold,
	vip = C.Gold,
	error = C.Bad,
}

function HudController.Toast(text: string, kind: string?)
	local accent = TOAST_COLORS[kind or "info"] or C.Blue
	local toast = Theme.make("Frame", {
		BackgroundColor3 = C.Panel,
		BackgroundTransparency = 0.1,
		Size = UDim2.fromScale(1, 0.22),
		Parent = toastHolder,
	}, { Theme.corner(0.3), Theme.stroke(accent, 2) })
	local label = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = accent,
		Size = UDim2.fromScale(0.94, 0.8),
		Position = UDim2.fromScale(0.03, 0.1),
		Text = text,
		Parent = toast,
	})
	Theme.textMax(28).Parent = label
	if kind == "levelup" then
		Theme.play("LevelUp")
	end
	task.delay(3.5, function()
		local t = TweenService:Create(toast, TweenInfo.new(0.4), { BackgroundTransparency = 1 })
		TweenService:Create(label, TweenInfo.new(0.4), { TextTransparency = 1 }):Play()
		t.Completed:Connect(function()
			toast:Destroy()
		end)
		t:Play()
	end)
end

-- Adds a big tap-friendly button to the bottom action bar.
function HudController.AddButton(text: string, accent: Color3, order: number, onClick: () -> ()): TextButton
	local btn = Theme.button({
		Name = text,
		Text = text,
		Accent = accent,
		LayoutOrder = order,
		Size = UDim2.fromScale(0.3, 1),
		Parent = buttonBar,
	}, function()
		Theme.play("Click")
		onClick()
	end)
	Theme.textMax(30).Parent = btn
	return btn
end

function HudController.GetGui(): ScreenGui
	return gui
end

function HudController.Init()
	build()
	(Remotes.Get("ProfileUpdated") :: RemoteEvent).OnClientEvent:Connect(apply);
	(Remotes.Get("Notify") :: RemoteEvent).OnClientEvent:Connect(HudController.Toast)

	-- The server also pushes on load; this covers the case where we connected late.
	task.spawn(function()
		local getProfile = Remotes.Get("GetProfile") :: RemoteFunction
		for _ = 1, 10 do
			local ok, snapshot = pcall(getProfile.InvokeServer, getProfile)
			if ok and snapshot then
				apply(snapshot)
				return
			end
			task.wait(2)
		end
	end)
end

return HudController
