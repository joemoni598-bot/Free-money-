--!strict
-- Theme: shared UI builders. Everything is Scale-based so layouts work on phones, tablets,
-- PC and console. Buttons get hover/press feedback and a minimum tap size.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)

local Theme = {}

Theme.Colors = Config.Colors
Theme.FontBold = Enum.Font.GothamBlack
Theme.FontMedium = Enum.Font.GothamMedium
Theme.MinTap = 48 -- px

-- Creates an instance with properties and children in one call.
function Theme.make(className: string, props: { [string]: any }?, children: { Instance }?): any
	local inst = Instance.new(className)
	local parent = nil
	for k, v in props or {} do
		if k == "Parent" then
			parent = v
		else
			(inst :: any)[k] = v
		end
	end
	for _, child in children or {} do
		child.Parent = inst
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

function Theme.corner(scale: number?): UICorner
	return Theme.make("UICorner", { CornerRadius = UDim.new(scale or 0.2, 0) })
end

function Theme.stroke(color: Color3?, thickness: number?): UIStroke
	return Theme.make("UIStroke", {
		Color = color or Theme.Colors.Purple,
		Thickness = thickness or 2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

function Theme.gradient(a: Color3, b: Color3, rotation: number?): UIGradient
	return Theme.make("UIGradient", { Color = ColorSequence.new(a, b), Rotation = rotation or 90 })
end

function Theme.textMax(px: number): UITextSizeConstraint
	return Theme.make("UITextSizeConstraint", { MaxTextSize = px, MinTextSize = 8 })
end

function Theme.screenGui(name: string, displayOrder: number?): ScreenGui
	local gui = Theme.make("ScreenGui", {
		Name = name,
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = displayOrder or 0,
	})
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	return gui
end

function Theme.panel(props: { [string]: any }): Frame
	local frame = Theme.make("Frame", props, {
		Theme.corner(0.08),
		Theme.stroke(Theme.Colors.Purple, 2),
		Theme.gradient(Theme.Colors.PanelLight, Theme.Colors.Void, 90),
	})
	frame.BackgroundColor3 = Color3.new(1, 1, 1)
	return frame
end

function Theme.label(props: { [string]: any }): TextLabel
	local base = {
		BackgroundTransparency = 1,
		Font = Theme.FontMedium,
		TextColor3 = Theme.Colors.White,
		TextScaled = true,
	}
	for k, v in props do
		base[k] = v
	end
	return Theme.make("TextLabel", base)
end

-- A neon button with hover and press tweens. `onClick` fires on mouse, touch and gamepad.
function Theme.button(props: { [string]: any }, onClick: () -> ()): TextButton
	local accent: Color3 = props.Accent or Theme.Colors.Purple
	props.Accent = nil
	local base = {
		AutoButtonColor = false,
		BackgroundColor3 = accent,
		Font = Theme.FontBold,
		TextColor3 = Theme.Colors.White,
		TextScaled = true,
	}
	for k, v in props do
		base[k] = v
	end
	local btn: TextButton = Theme.make("TextButton", base, {
		Theme.corner(0.3),
		Theme.stroke(Theme.Colors.Gold, 1.5),
		Theme.make("UIPadding", {
			PaddingLeft = UDim.new(0.08, 0),
			PaddingRight = UDim.new(0.08, 0),
			PaddingTop = UDim.new(0.15, 0),
			PaddingBottom = UDim.new(0.15, 0),
		}),
		Theme.make("UISizeConstraint", { MinSize = Vector2.new(Theme.MinTap, Theme.MinTap) }),
	})
	local scale = Theme.make("UIScale", { Parent = btn })
	local quick = TweenInfo.new(0.12, Enum.EasingStyle.Quad)
	btn.MouseEnter:Connect(function()
		TweenService:Create(scale, quick, { Scale = 1.05 }):Play()
	end)
	btn.MouseLeave:Connect(function()
		TweenService:Create(scale, quick, { Scale = 1 }):Play()
	end)
	btn.MouseButton1Down:Connect(function()
		TweenService:Create(scale, quick, { Scale = 0.94 }):Play()
	end)
	btn.MouseButton1Up:Connect(function()
		TweenService:Create(scale, quick, { Scale = 1 }):Play()
	end)
	btn.Activated:Connect(onClick)
	return btn
end

-- A centered modal panel with a title and close button. Returns (gui, panel, content).
-- `content` is the area below the title for the caller to fill.
function Theme.modal(name: string, title: string, aspect: number?): (ScreenGui, Frame, Frame)
	local gui = Theme.screenGui(name, 5)
	gui.Enabled = false
	local panel = Theme.panel({
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.62, 0.78),
		Parent = gui,
	})
	Theme.make("UIAspectRatioConstraint", { AspectRatio = aspect or 1.25, Parent = panel })
	Theme.make("UISizeConstraint", { MaxSize = Vector2.new(900, 720), Parent = panel })
	local titleLabel = Theme.label({
		Name = "Title",
		Font = Theme.FontBold,
		TextColor3 = Theme.Colors.Gold,
		Position = UDim2.fromScale(0.05, 0.02),
		Size = UDim2.fromScale(0.75, 0.1),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = title,
		Parent = panel,
	})
	Theme.textMax(40).Parent = titleLabel
	local close = Theme.button({
		Name = "Close",
		Text = "✕",
		Accent = Theme.Colors.Bad,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(0.97, 0.025),
		Size = UDim2.fromScale(0.09, 0.09),
		Parent = panel,
	}, function()
		gui.Enabled = false
	end)
	Theme.make("UIAspectRatioConstraint", { AspectRatio = 1, Parent = close })
	local content = Theme.make("Frame", {
		Name = "Content",
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0.04, 0.14),
		Size = UDim2.fromScale(0.92, 0.83),
		Parent = panel,
	})
	return gui, panel, content
end

-- Plays a short UI sound. Swap the asset IDs for your own uploaded sounds.
local soundCache: { [string]: Sound } = {}
Theme.Sounds = {
	Click = "rbxassetid://0",
	Stop = "rbxassetid://0",
	Perfect = "rbxassetid://0",
	LevelUp = "rbxassetid://0",
}
function Theme.play(name: string, volume: number?)
	local id = Theme.Sounds[name]
	if not id or id == "rbxassetid://0" then
		return
	end
	local s = soundCache[name]
	if not s then
		s = Instance.new("Sound")
		s.SoundId = id
		s.Parent = game:GetService("SoundService")
		soundCache[name] = s
	end
	s.Volume = volume or 0.6
	game:GetService("SoundService"):PlayLocalSound(s)
end

return Theme
