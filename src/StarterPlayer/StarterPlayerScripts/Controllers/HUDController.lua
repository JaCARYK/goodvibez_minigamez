--!strict
-- Persistent HUD: health bar (always), crosshair (during match), name banner.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local HUDController = {}
HUDController.__index = HUDController

local localPlayer = Players.LocalPlayer

function HUDController.new()
	local self = setmetatable({}, HUDController)
	self._inMatch = false
	self:_buildUI()
	self:_wireCharacter()
	return self
end

function HUDController:_buildUI()
	local gui = Instance.new("ScreenGui")
	gui.Name = "TouchgrassHUD"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 5
	gui.Parent = localPlayer:WaitForChild("PlayerGui")
	self.gui = gui

	-- ===== CROSSHAIR (center, hidden when not in match) =====
	local crosshair = Instance.new("Frame")
	crosshair.Name = "Crosshair"
	crosshair.AnchorPoint = Vector2.new(0.5, 0.5)
	crosshair.Position = UDim2.fromScale(0.5, 0.5)
	crosshair.Size = UDim2.fromOffset(20, 20)
	crosshair.BackgroundTransparency = 1
	crosshair.Visible = false
	crosshair.ZIndex = 5
	crosshair.Parent = gui

	for _, side in { "T", "B", "L", "R" } do
		local tick = Instance.new("Frame")
		tick.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
		tick.BorderSizePixel = 0
		tick.ZIndex = 6
		if side == "T" then
			tick.AnchorPoint = Vector2.new(0.5, 1)
			tick.Position = UDim2.fromScale(0.5, 0)
			tick.Size = UDim2.fromOffset(2, 8)
		elseif side == "B" then
			tick.AnchorPoint = Vector2.new(0.5, 0)
			tick.Position = UDim2.fromScale(0.5, 1)
			tick.Size = UDim2.fromOffset(2, 8)
		elseif side == "L" then
			tick.AnchorPoint = Vector2.new(1, 0.5)
			tick.Position = UDim2.fromScale(0, 0.5)
			tick.Size = UDim2.fromOffset(8, 2)
		else
			tick.AnchorPoint = Vector2.new(0, 0.5)
			tick.Position = UDim2.fromScale(1, 0.5)
			tick.Size = UDim2.fromOffset(8, 2)
		end
		tick.Parent = crosshair
	end
	self.crosshair = crosshair

	-- ===== HIT MARKER (flashes on damage dealt) =====
	local hitMarker = Instance.new("TextLabel")
	hitMarker.AnchorPoint = Vector2.new(0.5, 0.5)
	hitMarker.Position = UDim2.fromScale(0.5, 0.5)
	hitMarker.Size = UDim2.fromOffset(80, 80)
	hitMarker.BackgroundTransparency = 1
	hitMarker.Text = "X"
	hitMarker.TextColor3 = Color3.fromRGB(255, 80, 100)
	hitMarker.TextScaled = true
	hitMarker.Font = Enum.Font.LuckiestGuy
	hitMarker.TextStrokeTransparency = 0
	hitMarker.TextTransparency = 1
	hitMarker.ZIndex = 8
	hitMarker.Parent = gui
	self.hitMarker = hitMarker

	-- ===== PAINT CHARGES (Feed only — bottom-center) =====
	-- Three dots that light up with the player's team color as they pick up
	-- paint blobs. Hidden by default; the PaintController shows + updates it
	-- via setPaintCharges / hidePaintCharges when Feed mode is active.
	local paintFrame = Instance.new("Frame")
	paintFrame.Name = "PaintCharges"
	paintFrame.AnchorPoint = Vector2.new(0.5, 1)
	paintFrame.Position = UDim2.fromScale(0.5, 0.94)
	paintFrame.Size = UDim2.fromOffset(220, 56)
	paintFrame.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	paintFrame.BackgroundTransparency = 0.25
	paintFrame.BorderSizePixel = 0
	paintFrame.Visible = false
	paintFrame.ZIndex = 5
	paintFrame.Parent = gui
	local pcorner = Instance.new("UICorner")
	pcorner.CornerRadius = UDim.new(0, 12)
	pcorner.Parent = paintFrame
	local pstroke = Instance.new("UIStroke")
	pstroke.Color = Color3.fromRGB(255, 255, 255)
	pstroke.Thickness = 2
	pstroke.Parent = paintFrame

	local paintLabel = Instance.new("TextLabel")
	paintLabel.Name = "Label"
	paintLabel.AnchorPoint = Vector2.new(0, 0.5)
	paintLabel.Position = UDim2.new(0, 12, 0.5, 0)
	paintLabel.Size = UDim2.fromOffset(80, 36)
	paintLabel.BackgroundTransparency = 1
	paintLabel.Text = "PAINT"
	paintLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	paintLabel.TextScaled = true
	paintLabel.Font = Enum.Font.LuckiestGuy
	paintLabel.TextStrokeTransparency = 0
	paintLabel.ZIndex = 6
	paintLabel.Parent = paintFrame
	self.paintLabel = paintLabel

	self.paintDots = {}
	for i = 1, 3 do
		local dot = Instance.new("Frame")
		dot.Name = "Dot" .. i
		dot.AnchorPoint = Vector2.new(0, 0.5)
		dot.Position = UDim2.new(0, 100 + (i - 1) * 38, 0.5, 0)
		dot.Size = UDim2.fromOffset(30, 30)
		dot.BackgroundColor3 = Color3.fromRGB(80, 70, 110)
		dot.BorderSizePixel = 0
		dot.ZIndex = 6
		dot.Parent = paintFrame
		local dcorner = Instance.new("UICorner")
		dcorner.CornerRadius = UDim.new(1, 0)
		dcorner.Parent = dot
		local dstroke = Instance.new("UIStroke")
		dstroke.Color = Color3.fromRGB(255, 255, 255)
		dstroke.Thickness = 2
		dstroke.Parent = dot
		self.paintDots[i] = dot
	end
	self.paintFrame = paintFrame

	-- ===== PAINT RETICLE (Feed mobile only — small dot at screen center) =====
	-- Mobile players have no mouse cursor + no native screen-center indicator,
	-- so they can't tell where the camera ray is pointing for paint throws.
	-- This dot fills that gap. Hidden by default; setPaintReticleVisible(true)
	-- only shows it on touch-only devices so desktop isn't cluttered.
	local paintReticle = Instance.new("Frame")
	paintReticle.Name = "PaintReticle"
	paintReticle.AnchorPoint = Vector2.new(0.5, 0.5)
	paintReticle.Position = UDim2.fromScale(0.5, 0.5)
	paintReticle.Size = UDim2.fromOffset(14, 14)
	paintReticle.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	paintReticle.BackgroundTransparency = 0.25
	paintReticle.BorderSizePixel = 0
	paintReticle.Visible = false
	paintReticle.ZIndex = 6
	paintReticle.Parent = gui
	local prCorner = Instance.new("UICorner")
	prCorner.CornerRadius = UDim.new(1, 0)
	prCorner.Parent = paintReticle
	local prStroke = Instance.new("UIStroke")
	prStroke.Color = Color3.fromRGB(20, 30, 50)
	prStroke.Thickness = 2
	prStroke.Parent = paintReticle
	self.paintReticle = paintReticle

	-- ===== DAMAGE VIGNETTE (red flash when taking damage) =====
	local vignette = Instance.new("Frame")
	vignette.Size = UDim2.fromScale(1, 1)
	vignette.BackgroundColor3 = Color3.fromRGB(180, 30, 40)
	vignette.BackgroundTransparency = 1
	vignette.BorderSizePixel = 0
	vignette.ZIndex = 4
	vignette.Parent = gui
	self.vignette = vignette
end

function HUDController:_wireCharacter()
	-- Health-bar UI is gone (each minigame shows its own health/score in the
	-- top-right). This hook still exists so the damage vignette flashes the
	-- screen red when HP drops, which sells "you got hit" without needing a
	-- persistent bar.
	local function bind(character: Model)
		local hum = character:FindFirstChildOfClass("Humanoid")
		if not hum then
			return
		end
		hum.HealthChanged:Connect(function(_newHealth)
			TweenService:Create(self.vignette, TweenInfo.new(0.08), { BackgroundTransparency = 0.55 }):Play()
			task.delay(0.1, function()
				TweenService:Create(self.vignette, TweenInfo.new(0.4), { BackgroundTransparency = 1 }):Play()
			end)
		end)
	end
	if localPlayer.Character then
		bind(localPlayer.Character)
	end
	localPlayer.CharacterAdded:Connect(bind)
end

function HUDController:setInMatch(active: boolean)
	self._inMatch = active
	self.crosshair.Visible = active
end

-- Show + update the paint charges display. `count` of 0 keeps the frame
-- visible but dims all three dots (so the player can see why their click
-- isn't doing anything and looks for a blob to pick up).
function HUDController:setPaintCharges(count: number, max: number)
	if not self.paintFrame then
		return
	end
	self.paintFrame.Visible = true
	local litColor = Color3.fromRGB(245, 245, 230)
	local dimColor = Color3.fromRGB(80, 70, 110)
	for i, dot in self.paintDots do
		dot.BackgroundColor3 = (i <= count) and litColor or dimColor
	end
	if self.paintLabel then
		self.paintLabel.Text = (count > 0) and "PAINT" or "FIND"
	end
end

function HUDController:hidePaintCharges()
	if self.paintFrame then
		self.paintFrame.Visible = false
	end
end

-- Mobile-only aim dot. Desktop already has a mouse cursor + the weapon-style
-- crosshair shown via setInMatch, so showing another reticle there would just
-- be visual clutter. Touch-only devices have no equivalent, so it's worth it.
function HUDController:setPaintReticleVisible(visible: boolean)
	if not self.paintReticle then
		return
	end
	local isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	self.paintReticle.Visible = visible and isMobile
end

function HUDController:flashHitMarker()
	self.hitMarker.TextTransparency = 0
	self.hitMarker.Size = UDim2.fromOffset(60, 60)
	TweenService:Create(self.hitMarker, TweenInfo.new(0.25), { TextTransparency = 1 }):Play()
	TweenService:Create(
		self.hitMarker,
		TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Size = UDim2.fromOffset(80, 80) }
	):Play()
end

return HUDController
