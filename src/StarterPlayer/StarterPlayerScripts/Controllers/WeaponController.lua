--!strict
-- WeaponController — click to fire the universal Splat Gun.
-- Predicts visual on click + listens to WeaponHit broadcasts to draw bolts
-- from any shooter. Server is authoritative; client just sends origin/direction.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local WeaponController = {}
WeaponController.__index = WeaponController

local localPlayer = Players.LocalPlayer

function WeaponController.new(hud)
	local self = setmetatable({}, WeaponController)
	self._hud = hud
	self._lastFire = 0
	self._enabled = false
	return self
end

function WeaponController:start()
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed then
			return
		end
		if not self._enabled then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			self:_tryFire()
		end
	end)

	Remotes.event("WeaponHit").OnClientEvent:Connect(function(payload)
		self:_drawBolt(payload.from, payload.to, payload.color)
	end)

	Remotes.event("DamageDealt").OnClientEvent:Connect(function(_targetName, _targetUserId)
		self._hud:flashHitMarker()
	end)
end

function WeaponController:setEnabled(enabled: boolean)
	self._enabled = enabled
end

function WeaponController:_tryFire()
	local now = os.clock()
	if now - self._lastFire < GameConfig.SPLAT_GUN_FIRE_RATE then
		return
	end
	self._lastFire = now

	local character = localPlayer.Character
	if not character then
		return
	end
	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end

	-- Origin: roughly the character's hand height. Direction: from the camera focus point.
	local origin = hrp.Position + Vector3.new(0, 1, 0)
	local screenCenter = cam.ViewportSize * 0.5
	local mouseRay = cam:ViewportPointToRay(screenCenter.X, screenCenter.Y)
	local target = mouseRay.Origin + mouseRay.Direction.Unit * GameConfig.SPLAT_GUN_RANGE
	local direction = (target - origin).Unit

	Remotes.event("FireWeapon"):FireServer(origin, direction)
end

function WeaponController:_drawBolt(from: Vector3, to: Vector3, color: Color3)
	local diff = to - from
	local distance = diff.Magnitude
	if distance < 0.5 then
		return
	end

	local bolt = Instance.new("Part")
	bolt.Name = "SplatBolt"
	bolt.Anchored = true
	bolt.CanCollide = false
	bolt.CanQuery = false
	bolt.CastShadow = false
	bolt.Material = Enum.Material.Neon
	bolt.Color = color or Color3.fromRGB(255, 230, 80)
	bolt.Size = Vector3.new(0.3, 0.3, distance)
	bolt.CFrame = CFrame.lookAt(from + diff * 0.5, to)
	bolt.Parent = Workspace

	local tween = TweenService:Create(
		bolt,
		TweenInfo.new(0.25),
		{ Transparency = 1, Size = Vector3.new(0.05, 0.05, distance) }
	)
	tween:Play()
	Debris:AddItem(bolt, 0.3)

	-- Splat decal at hit point.
	local splat = Instance.new("Part")
	splat.Name = "Splat"
	splat.Anchored = true
	splat.CanCollide = false
	splat.CanQuery = false
	splat.CastShadow = false
	splat.Size = Vector3.new(2, 0.05, 2)
	splat.Material = Enum.Material.Neon
	splat.Color = color or Color3.fromRGB(255, 230, 80)
	splat.Transparency = 0.2
	splat.CFrame = CFrame.new(to) * CFrame.Angles(math.rad(math.random(0, 360)), 0, 0)
	splat.Parent = Workspace
	TweenService:Create(splat, TweenInfo.new(1.5), { Transparency = 1 }):Play()
	Debris:AddItem(splat, 1.6)
end

return WeaponController
