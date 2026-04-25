--!strict
-- Programmatic Roblox-style character builder for FRIEND + zombies.
-- Anchored HumanoidRootPart, CFrame-animated by the calling service.
-- Body parts are non-colliding so players can shoot through them as needed
-- and walk past zombies — combat is range-based, no body blocking needed.

local CharacterFactory = {}

local function newPart(parent: Instance, props: { [string]: any }): Part
	local p = Instance.new("Part")
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Parent = parent
	return p
end

local function weldTo(rootPart: BasePart, child: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = rootPart
	w.Part1 = child
	w.Parent = rootPart
end

local function newHealthBar(model: Model, hum: Humanoid, color: Color3, height: number)
	local head = model:FindFirstChild("Head") :: BasePart?
	local adornee = head or model.PrimaryPart
	if not adornee then
		return
	end

	local bg = Instance.new("BillboardGui")
	bg.Adornee = adornee
	bg.Size = UDim2.new(0, 120, 0, 18)
	bg.StudsOffsetWorldSpace = Vector3.new(0, height, 0)
	bg.AlwaysOnTop = true
	bg.Parent = adornee

	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundColor3 = Color3.fromRGB(15, 12, 25)
	frame.BorderSizePixel = 0
	frame.Parent = bg
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(1, 0)
	c.Parent = frame

	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = color
	fill.BorderSizePixel = 0
	fill.Parent = frame
	local fc = Instance.new("UICorner")
	fc.CornerRadius = UDim.new(1, 0)
	fc.Parent = fill

	hum.HealthChanged:Connect(function(hp)
		fill.Size = UDim2.fromScale(math.max(0, hp / hum.MaxHealth), 1)
	end)
end

function CharacterFactory.buildFriend(parent: Instance, position: Vector3, maxHealth: number): Model
	local model = Instance.new("Model")
	model.Name = "Friend"

	local hrp = newPart(model, {
		Name = "HumanoidRootPart",
		Size = Vector3.new(2, 2, 1),
		CFrame = CFrame.new(position),
		Anchored = true,
		CanCollide = false,
		Transparency = 1,
		Material = Enum.Material.SmoothPlastic,
	})

	local torso = newPart(model, {
		Name = "Torso",
		Size = Vector3.new(2, 2, 1),
		CFrame = CFrame.new(position),
		Anchored = false,
		CanCollide = false,
		Color = Color3.fromRGB(255, 130, 200),
		Material = Enum.Material.SmoothPlastic,
	})
	weldTo(hrp, torso)

	local head = newPart(model, {
		Name = "Head",
		Size = Vector3.new(1.5, 1.5, 1.5),
		CFrame = CFrame.new(position + Vector3.new(0, 1.75, 0)),
		Anchored = false,
		CanCollide = false,
		Color = Color3.fromRGB(255, 220, 200),
		Material = Enum.Material.SmoothPlastic,
		Shape = Enum.PartType.Ball,
	})
	weldTo(hrp, head)

	-- Smiley face on the head.
	local face = Instance.new("Decal")
	face.Texture = "rbxasset://textures/face.png"
	face.Face = Enum.NormalId.Front
	face.Parent = head

	local hum = Instance.new("Humanoid")
	hum.MaxHealth = maxHealth
	hum.Health = maxHealth
	hum.DisplayName = "FRIEND"
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	hum.Parent = model

	model.PrimaryPart = hrp
	model:SetAttribute("Invulnerable", true) -- players won't damage FRIEND via splat gun
	model:SetAttribute("CharacterTag", "Friend")
	model.Parent = parent

	newHealthBar(model, hum, Color3.fromRGB(255, 130, 200), 3)
	return model
end

function CharacterFactory.buildZombie(parent: Instance, position: Vector3, maxHealth: number): Model
	local model = Instance.new("Model")
	model.Name = "Zombie"

	local hrp = newPart(model, {
		Name = "HumanoidRootPart",
		Size = Vector3.new(2, 2, 1),
		CFrame = CFrame.new(position),
		Anchored = true,
		CanCollide = false,
		Transparency = 1,
	})

	local torso = newPart(model, {
		Name = "Torso",
		Size = Vector3.new(2, 2.5, 1),
		CFrame = CFrame.new(position),
		Anchored = false,
		CanCollide = false,
		Color = Color3.fromRGB(80, 130, 80),
		Material = Enum.Material.Slate,
	})
	weldTo(hrp, torso)

	local head = newPart(model, {
		Name = "Head",
		Size = Vector3.new(1.4, 1.4, 1.4),
		CFrame = CFrame.new(position + Vector3.new(0, 1.95, 0)),
		Anchored = false,
		CanCollide = false,
		Color = Color3.fromRGB(110, 160, 100),
		Material = Enum.Material.Slate,
		Shape = Enum.PartType.Ball,
	})
	weldTo(hrp, head)

	-- Angry-eyes face: two small black eye decals via parts.
	local eyeL = newPart(head, {
		Size = Vector3.new(0.25, 0.25, 0.1),
		CFrame = head.CFrame * CFrame.new(-0.35, 0.1, -0.7),
		Color = Color3.fromRGB(20, 20, 20),
		Material = Enum.Material.Neon,
		CanCollide = false,
	})
	weldTo(head, eyeL)
	local eyeR = newPart(head, {
		Size = Vector3.new(0.25, 0.25, 0.1),
		CFrame = head.CFrame * CFrame.new(0.35, 0.1, -0.7),
		Color = Color3.fromRGB(20, 20, 20),
		Material = Enum.Material.Neon,
		CanCollide = false,
	})
	weldTo(head, eyeR)

	local hum = Instance.new("Humanoid")
	hum.MaxHealth = maxHealth
	hum.Health = maxHealth
	hum.DisplayName = "TROLL"
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOn
	hum.Parent = model

	model.PrimaryPart = hrp
	model:SetAttribute("CharacterTag", "Zombie")
	model.Parent = parent

	return model
end

return CharacterFactory
