--!strict
-- HudController: Cash counter, the floor/depth dial (shown during runs from Phase 3),
-- toast notifications, and the bottom action bar that other controllers add buttons to.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Format)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Signal = require(ReplicatedStorage.Shared.Signal)
local Theme = require(script.Parent.Parent.UI.Theme)

local HudController = {}

-- Latest server snapshot, readable by other controllers.
HudController.Snapshot = nil :: { [string]: any }?
HudController.Changed = Signal.new() -- (snapshot)

local C = Theme.Colors
local gui: ScreenGui
local cashLabel: TextLabel
local cashPill: Frame
local depthDial: Frame
local depthLabel: TextLabel
local toastHolder: Frame
local buttonBar: Frame
local shownCash: number? = nil
local cashTween: Tween? = nil

local function cashText(n: number): string
	return Config.Currency.Symbol .. (if n < 1e6 then Format.Commas(n) else Format.Short(n))
end

local function build()
	gui = Theme.screenGui("HUD", 1)

	-- Cash pill (top-right, under the Roblox menu buttons)
	cashPill = Theme.make("Frame", {
		Name = "CashPill",
		AnchorPoint = Vector2.new(1, 0),
		BackgroundColor3 = Color3.new(1, 1, 1),
		Position = UDim2.new(0.99, 0, 0.02, 0),
		Size = UDim2.fromScale(0.18, 0.07),
		Parent = gui,
	}, {
		Theme.corner(1),
		Theme.stroke(C.Clover, 2.5),
		Theme.gradient(C.PanelLight, C.Night, 90),
		Theme.make("UISizeConstraint", { MinSize = Vector2.new(140, 40), MaxSize = Vector2.new(300, 64) }),
	})
	cashLabel = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Good,
		Position = UDim2.fromScale(0.06, 0.1),
		Size = UDim2.fromScale(0.88, 0.8),
		Text = cashText(0),
		Parent = cashPill,
	})

	-- Depth dial (top-center). Hidden in the lobby; runs show it from Phase 3.
	depthDial = Theme.panel({
		Name = "DepthDial",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.02),
		Size = UDim2.fromScale(0.2, 0.07),
		Visible = false,
		Parent = gui,
	})
	Theme.make("UISizeConstraint", { MinSize = Vector2.new(160, 40), MaxSize = Vector2.new(320, 64), Parent = depthDial })
	depthLabel = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Brass,
		Position = UDim2.fromScale(0.05, 0.1),
		Size = UDim2.fromScale(0.9, 0.8),
		Text = "FLOOR 1",
		Parent = depthDial,
	})

	-- Bottom-center action bar
	buttonBar = Theme.make("Frame", {
		Name = "ActionBar",
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.5, 0.97),
		Size = UDim2.fromScale(0.5, 0.09),
		Parent = gui,
	}, {
		Theme.make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0.02, 0),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		Theme.make("UISizeConstraint", { MinSize = Vector2.new(260, 50), MaxSize = Vector2.new(700, 80) }),
	})

	-- Toasts (top-center, below the depth dial)
	toastHolder = Theme.make("Frame", {
		Name = "Toasts",
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.5, 0.11),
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

-- Animates the Cash number from what's shown to the new value, with a little pulse.
local function setCash(target: number)
	if shownCash == nil then
		shownCash = target
		cashLabel.Text = cashText(target)
		return
	end
	if target == shownCash then
		return
	end
	local from = shownCash :: number
	shownCash = target
	if cashTween then
		cashTween:Cancel()
	end
	local value = Instance.new("NumberValue")
	value.Value = from
	value.Changed:Connect(function(v)
		cashLabel.Text = cashText(v)
	end)
	cashTween = TweenService:Create(value, TweenInfo.new(0.5, Enum.EasingStyle.Quad), { Value = target })
	local tween = cashTween :: Tween
	tween.Completed:Connect(function()
		cashLabel.Text = cashText(target)
		value:Destroy()
	end)
	tween:Play()
	if target > from then
		local scale = cashPill:FindFirstChildOfClass("UIScale") or Theme.make("UIScale", { Parent = cashPill })
		scale.Scale = 1.12
		TweenService:Create(scale, TweenInfo.new(0.3, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	end
end

local function apply(snapshot: { [string]: any }?)
	if not snapshot then
		return
	end
	HudController.Snapshot = snapshot
	setCash(snapshot.Cash or 0)
	HudController.Changed:Fire(snapshot)
end

local TOAST_COLORS = {
	info = C.White,
	good = C.Good,
	error = C.Bad,
	warning = C.Danger,
	rare = C.Brass,
}

function HudController.Toast(text: string, kind: string?)
	local accent = TOAST_COLORS[kind or "info"] or C.White
	local toast = Theme.make("Frame", {
		BackgroundColor3 = C.Panel,
		BackgroundTransparency = 0.08,
		Size = UDim2.fromScale(1, 0.22),
		Parent = toastHolder,
	}, { Theme.corner(0.3), Theme.stroke(accent, 2) })
	local label = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = accent,
		Position = UDim2.fromScale(0.03, 0.1),
		Size = UDim2.fromScale(0.94, 0.8),
		Text = text,
		Parent = toast,
	})
	Theme.textMax(28).Parent = label
	local scale = Theme.make("UIScale", { Scale = 0.6, Parent = toast })
	TweenService:Create(scale, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	task.delay(3.5, function()
		TweenService:Create(label, TweenInfo.new(0.4), { TextTransparency = 1 }):Play()
		local fade = TweenService:Create(toast, TweenInfo.new(0.4), { BackgroundTransparency = 1 })
		fade.Completed:Connect(function()
			toast:Destroy()
		end)
		fade:Play()
	end)
end

-- Shows or hides the depth dial. Text example: "FLOOR 7 · THE MOLTEN WORKS"
function HudController.SetDepth(text: string?)
	depthDial.Visible = text ~= nil
	if text then
		depthLabel.Text = text
	end
end

-- Adds a big, tap-friendly button to the bottom action bar.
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
	build();
	(Remotes.Get("ProfileUpdated") :: RemoteEvent).OnClientEvent:Connect(apply);
	(Remotes.Get("Notify") :: RemoteEvent).OnClientEvent:Connect(HudController.Toast)

	-- The server pushes on load too; this covers connecting late.
	task.spawn(function()
		local getProfile = Remotes.Get("GetProfile") :: RemoteFunction
		for _ = 1, 15 do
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
