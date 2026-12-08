--!strict
-- BaseController: the client side of personal bases.
--   * HOME button (asks the server to teleport you home).
--   * A "YOUR BASE" marker that floats over your base and can be seen across the map.
--   * On first join: a guide beam from your character to your Cash Pad.
--   * "+$123" pop when you collect at the Cash Pad.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Format = require(ReplicatedStorage.Shared.Format)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Theme = require(script.Parent.Parent.UI.Theme)
local HudController = require(script.Parent.HudController)

local BaseController = {}

local C = Theme.Colors
local localPlayer = Players.LocalPlayer
local myBase: Model? = nil
local guideBeam: Beam? = nil

local function addMarker(base: Model)
	local sign = base:FindFirstChild("SignBoard") :: BasePart?
	if not sign then
		return
	end
	local old = sign:FindFirstChild("YourBaseMarker")
	if old then
		old:Destroy()
	end
	local bb = Instance.new("BillboardGui")
	bb.Name = "YourBaseMarker"
	bb.Size = UDim2.fromOffset(160, 60)
	bb.StudsOffset = Vector3.new(0, 7, 0)
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	local label = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Clover,
		Size = UDim2.fromScale(1, 0.6),
		Text = "YOUR BASE",
		Parent = bb,
	})
	Theme.make("UIStroke", { Color = C.Night, Thickness = 3, Parent = label })
	local arrow = Theme.label({
		Font = Theme.FontBold,
		TextColor3 = C.Clover,
		Position = UDim2.fromScale(0, 0.55),
		Size = UDim2.fromScale(1, 0.45),
		Text = "▼",
		Parent = bb,
	})
	Theme.make("UIStroke", { Color = C.Night, Thickness = 3, Parent = arrow })
	-- Gentle bob
	TweenService:Create(
		bb,
		TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ StudsOffset = Vector3.new(0, 8.5, 0) }
	):Play()
	bb.Parent = sign -- the marker is created locally, so only you see it
end

-- A beam from your character to your Cash Pad, shown until you step on the pad once.
local function showGuide(base: Model)
	local pad = base:FindFirstChild("CashPad") :: BasePart?
	local char = localPlayer.Character or localPlayer.CharacterAdded:Wait()
	local root = char:WaitForChild("HumanoidRootPart", 10) :: BasePart?
	if not pad or not root then
		return
	end
	local a0 = Instance.new("Attachment")
	a0.Parent = root
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, 1, 0)
	a1.Parent = pad
	local beam = Instance.new("Beam")
	beam.Attachment0 = a0
	beam.Attachment1 = a1
	beam.Color = ColorSequence.new(C.Clover)
	beam.Width0 = 0.6
	beam.Width1 = 0.6
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.TextureSpeed = 2
	beam.Parent = root
	guideBeam = beam
	HudController.Toast("Step on the green Cash Pad to collect your Cash!", "good")
end

local function onCashCollected(amount: number, _position: Vector3)
	HudController.Toast(("Collected %s%s"):format(Config.Currency.Symbol, Format.Commas(amount)), "good")
	Theme.play("Click", 0.5)
	if guideBeam then
		guideBeam:Destroy()
		guideBeam = nil
	end
end

function BaseController.Init()
	local goHome = Remotes.Get("GoHome") :: RemoteEvent
	HudController.AddButton("HOME", C.Clover, 1, function()
		goHome:FireServer()
	end);

	(Remotes.Get("BaseAssigned") :: RemoteEvent).OnClientEvent:Connect(function(base: Model?, isFirstJoin: boolean)
		if not base then
			return
		end
		myBase = base
		addMarker(base)
		if isFirstJoin then
			task.spawn(showGuide, base)
		end
	end);
	(Remotes.Get("CashCollected") :: RemoteEvent).OnClientEvent:Connect(onCashCollected)
end

function BaseController.GetBase(): Model?
	return myBase
end

return BaseController
