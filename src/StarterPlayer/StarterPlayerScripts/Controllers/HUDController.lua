--!strict
-- Persistent HUD: health bar (always), crosshair (during match), name banner.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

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

	-- ===== HEALTH BAR (bottom-left) =====
	local healthFrame = Instance.new("Frame")
	healthFrame.Name = "Health"
	healthFrame.AnchorPoint = Vector2.new(0, 1)
	healthFrame.Position = UDim2.fromScale(0.02, 0.96)
	healthFrame.Size = UDim2.fromScale(0.22, 0.04)
	healthFrame.BackgroundColor3 = Color3.fromRGB(20, 18, 32)
	healthFrame.BorderSizePixel = 0
	healthFrame.ZIndex = 5
	healthFrame.Parent = gui
	local hcorner = Instance.new("UICorner")
	hcorner.CornerRadius = UDim.new(1, 0)
	hcorner.Parent = healthFrame
	local hstroke = Instance.new("UIStroke")
	hstroke.Color = Color3.fromRGB(255, 255, 255)
	hstroke.Thickness = 2
	hstroke.Parent = healthFrame

	local healthFill = Instance.new("Frame")
	healthFill.Name = "Fill"
	healthFill.Size = UDim2.fromScale(1, 1)
	healthFill.BackgroundColor3 = Color3.fromRGB(80, 220, 100)
	healthFill.BorderSizePixel = 0
	healthFill.ZIndex = 6
	healthFill.Parent = healthFrame
	local hfcorner = Instance.new("UICorner")
	hfcorner.CornerRadius = UDim.new(1, 0)
	hfcorner.Parent = healthFill

	local healthText = Instance.new("TextLabel")
	healthText.BackgroundTransparency = 1
	healthText.Size = UDim2.fromScale(1, 1)
	healthText.Text = "100"
	healthText.TextColor3 = Color3.fromRGB(255, 255, 255)
	healthText.TextScaled = true
	healthText.Font = Enum.Font.LuckiestGuy
	healthText.TextStrokeTransparency = 0
	healthText.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	healthText.ZIndex = 7
	healthText.Parent = healthFrame
	self.healthFill = healthFill
	self.healthText = healthText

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
	local function bind(character: Model)
		local hum = character:FindFirstChildOfClass("Humanoid")
		if not hum then
			return
		end
		local function update()
			local pct = hum.Health / hum.MaxHealth
			self.healthFill.Size = UDim2.fromScale(math.max(0, pct), 1)
			self.healthText.Text = tostring(math.floor(hum.Health))
			if pct > 0.66 then
				self.healthFill.BackgroundColor3 = Color3.fromRGB(80, 220, 100)
			elseif pct > 0.33 then
				self.healthFill.BackgroundColor3 = Color3.fromRGB(255, 220, 60)
			else
				self.healthFill.BackgroundColor3 = Color3.fromRGB(230, 60, 80)
			end
		end
		update()
		hum.HealthChanged:Connect(function(newHealth)
			update()
			-- Damage vignette flash if HP dropped.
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

function HUDController:flashHitMarker()
	self.hitMarker.TextTransparency = 0
	self.hitMarker.Size = UDim2.fromOffset(60, 60)
	TweenService:Create(self.hitMarker, TweenInfo.new(0.25), { TextTransparency = 1 }):Play()
	TweenService
		:Create(
			self.hitMarker,
			TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Size = UDim2.fromOffset(80, 80) }
		)
		:Play()
end

return HUDController
