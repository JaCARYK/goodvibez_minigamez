--!strict
-- Builds Roblox-style R6 characters for FRIEND + bullies using
-- Players:CreateHumanoidModelFromDescription. No external asset IDs needed —
-- HumanoidDescription only sets body colors so the call works in any place
-- without marketplace permissions. If the API itself fails for some reason,
-- a procedural blocky model is used as a fallback.

local Players = game:GetService("Players")

local CharacterFactory = {}

-- ============================================================================
-- PROCEDURAL LIMB ANIMATION
-- ----------------------------------------------------------------------------
-- We can't use Roblox's animation system on these characters: every part is
-- anchored (so PivotTo can drive the rig without physics fighting), and
-- anchored parts ignore Motor6Ds — which is exactly what AnimationTracks
-- modify. So we rotate the limbs ourselves each tick: cache each limb's
-- joint position + rest pose at spawn, then per-tick set its CFrame as
-- (HRP * jointInHRP * Angles(swing,0,0) * partFromJoint). Intensity = 0
-- restores the rest pose, so idle characters automatically settle.
-- ============================================================================

type AnimJoint = {
	part: BasePart,
	jointInHRP: CFrame,
	partFromJoint: CFrame,
	name: string,
}
type AnimEntry = { joints: { AnimJoint }, time: number }

local _animState: { [Model]: AnimEntry } = {}

-- Standard R6 joint positions in HRP-local coordinates. The joint is at the
-- TOP of the limb (where it attaches to the torso), so a rotation around the
-- joint's X axis swings the limb forward/back like a stride.
local R6_JOINTS = {
	["Right Leg"] = Vector3.new(0.5, -1, 0),
	["Left Leg"] = Vector3.new(-0.5, -1, 0),
	["Right Arm"] = Vector3.new(1.5, 1, 0),
	["Left Arm"] = Vector3.new(-1.5, 1, 0),
}

function CharacterFactory.captureRig(model: Model)
	local hrp = model.PrimaryPart
	if not hrp then
		return
	end
	local hrpInv = hrp.CFrame:Inverse()
	local joints: { AnimJoint } = {}
	for partName, jointPos in R6_JOINTS do
		local part = model:FindFirstChild(partName)
		if part and part:IsA("BasePart") then
			local jointInHRP = CFrame.new(jointPos)
			local partInHRP = hrpInv * part.CFrame
			local partFromJoint = jointInHRP:Inverse() * partInHRP
			table.insert(joints, {
				part = part,
				jointInHRP = jointInHRP,
				partFromJoint = partFromJoint,
				name = partName,
			})
		end
	end
	_animState[model] = { joints = joints, time = 0 }
end

function CharacterFactory.releaseRig(model: Model)
	_animState[model] = nil
end

-- intensity 0..1+ scales the swing amplitude (0 = idle/rest pose).
-- frequency = swings per second.
function CharacterFactory.tickWalk(model: Model, dt: number, intensity: number, frequency: number)
	local state = _animState[model]
	if not state then
		return
	end
	if model:GetAttribute("Toppling") then
		return
	end
	state.time += dt * frequency
	local hrp = model.PrimaryPart
	if not hrp then
		return
	end
	local hrpCF = hrp.CFrame
	local s = math.sin(state.time)
	local legSwing = s * 0.55 * intensity
	local armSwing = s * 0.4 * intensity

	for _, j in state.joints do
		if not j.part.Parent then
			continue
		end
		local angle = 0
		if j.name == "Right Leg" then
			angle = legSwing
		elseif j.name == "Left Leg" then
			angle = -legSwing
		elseif j.name == "Right Arm" then
			angle = -armSwing
		elseif j.name == "Left Arm" then
			angle = armSwing
		end
		j.part.CFrame = hrpCF * j.jointInHRP * CFrame.Angles(angle, 0, 0) * j.partFromJoint
	end
end

-- Cheer pose: arms raised overhead, swaying. Legs neutral (the bouncing pivot
-- in BlockParty.tickFinishCrowd handles the up/down hop).
function CharacterFactory.tickCheer(model: Model, dt: number)
	local state = _animState[model]
	if not state then
		return
	end
	state.time += dt
	local hrp = model.PrimaryPart
	if not hrp then
		return
	end
	local hrpCF = hrp.CFrame
	-- Arms swing wide overhead, slightly out-of-phase between left and right.
	local now = os.clock()
	local rightArm = math.pi * 0.85 + math.sin(now * 5) * 0.25
	local leftArm = math.pi * 0.85 + math.sin(now * 5 + math.pi) * 0.25

	for _, j in state.joints do
		if not j.part.Parent then
			continue
		end
		local angle = 0
		if j.name == "Right Arm" then
			angle = rightArm
		elseif j.name == "Left Arm" then
			angle = leftArm
		end
		j.part.CFrame = hrpCF * j.jointInHRP * CFrame.Angles(angle, 0, 0) * j.partFromJoint
	end
end

-- Pivots `model` so the rig's lowest part sits on `footPosition.Y`, while
-- HRP X/Z = footPosition X/Z. Robust to whatever leg/torso dimensions the
-- chosen rig type ends up with — measures the actual rig instead of guessing.
local function placeOnGround(model: Model, footPosition: Vector3)
	local hrp = model.PrimaryPart
	if not hrp then
		return
	end
	local lowestY = math.huge
	for _, p in model:GetDescendants() do
		if p:IsA("BasePart") then
			local minY = p.Position.Y - p.Size.Y / 2
			if minY < lowestY then
				lowestY = minY
			end
		end
	end
	if lowestY == math.huge then
		model:PivotTo(CFrame.new(footPosition))
		return
	end
	local hrpAboveFeet = hrp.Position.Y - lowestY
	model:PivotTo(CFrame.new(footPosition.X, footPosition.Y + hrpAboveFeet, footPosition.Z))
end

local function configureCharacter(
	model: Model,
	parent: Instance,
	position: Vector3,
	displayName: string,
	maxHealth: number,
	billColor: Color3,
	tag: string,
	invulnerable: boolean
)
	model.Name = displayName

	-- Anchor every part so calling services can drive motion via :PivotTo
	-- without fighting Roblox's Humanoid physics state.
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Anchored = true
			descendant.CanCollide = false
		end
	end

	local hum = model:FindFirstChildOfClass("Humanoid")
	if not hum then
		hum = Instance.new("Humanoid")
		hum.Parent = model
	end
	hum.MaxHealth = maxHealth
	hum.Health = maxHealth
	hum.WalkSpeed = 0
	hum.AutoRotate = false
	hum.RequiresNeck = false
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	hum.DisplayName = displayName
	hum.BreakJointsOnDeath = false

	-- Make sure PrimaryPart is set so :PivotTo works on the rig as one body.
	if not model.PrimaryPart then
		local hrp = model:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hrp then
			model.PrimaryPart = hrp
		else
			for _, descendant in model:GetDescendants() do
				if descendant:IsA("BasePart") then
					model.PrimaryPart = descendant
					break
				end
			end
		end
	end

	if model.PrimaryPart then
		-- `position` is interpreted as the surface the character should stand on.
		placeOnGround(model, position)
	end

	model:SetAttribute("CharacterTag", tag)
	if invulnerable then
		model:SetAttribute("Invulnerable", true)
	end

	model.Parent = parent

	-- Floating health bar + name plate over the head.
	local adornee: BasePart? = (model:FindFirstChild("Head") :: BasePart?) or model.PrimaryPart
	if adornee then
		local bg = Instance.new("BillboardGui")
		bg.Adornee = adornee
		bg.Name = "TGNameplate"
		bg.Size = UDim2.new(0, 140, 0, 36)
		bg.StudsOffsetWorldSpace = Vector3.new(0, 3.2, 0)
		bg.AlwaysOnTop = true
		bg.MaxDistance = 650
		bg.Parent = adornee

		local nameLabel = Instance.new("TextLabel")
		nameLabel.AnchorPoint = Vector2.new(0.5, 0)
		nameLabel.Position = UDim2.fromScale(0.5, 0)
		nameLabel.Size = UDim2.fromScale(1, 0.55)
		nameLabel.BackgroundTransparency = 1
		nameLabel.Text = displayName
		nameLabel.TextColor3 = billColor
		nameLabel.TextScaled = true
		nameLabel.TextStrokeTransparency = 0
		nameLabel.Font = Enum.Font.LuckiestGuy
		nameLabel.Parent = bg

		local barBg = Instance.new("Frame")
		barBg.AnchorPoint = Vector2.new(0.5, 1)
		barBg.Position = UDim2.fromScale(0.5, 1)
		barBg.Size = UDim2.fromScale(0.92, 0.32)
		barBg.BackgroundColor3 = Color3.fromRGB(15, 12, 25)
		barBg.BorderSizePixel = 0
		barBg.Parent = bg
		local bc = Instance.new("UICorner")
		bc.CornerRadius = UDim.new(1, 0)
		bc.Parent = barBg

		local fill = Instance.new("Frame")
		fill.Size = UDim2.fromScale(1, 1)
		fill.BackgroundColor3 = billColor
		fill.BorderSizePixel = 0
		fill.Parent = barBg
		local fc = Instance.new("UICorner")
		fc.CornerRadius = UDim.new(1, 0)
		fc.Parent = fill

		hum.HealthChanged:Connect(function(hp)
			fill.Size = UDim2.fromScale(math.max(0, hp / hum.MaxHealth), 1)
		end)
	end

	-- Cache the rig's rest pose so per-tick limb animation can return to it.
	CharacterFactory.captureRig(model)

	return model
end

local function tryCreateFromDescription(setupDescription: (HumanoidDescription) -> ()): Model?
	local desc = Instance.new("HumanoidDescription")
	setupDescription(desc)
	local ok, model = pcall(function()
		return Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R6)
	end)
	if ok and typeof(model) == "Instance" and model:IsA("Model") then
		return model
	end
	if not ok then
		warn("[CharacterFactory] CreateHumanoidModelFromDescription failed: " .. tostring(model))
	end
	return nil
end

function CharacterFactory.preload()
	-- Nothing to warm now that we don't depend on InsertService.
end

function CharacterFactory.buildFriend(parent: Instance, position: Vector3, maxHealth: number): Model
	local model = tryCreateFromDescription(function(desc)
		-- Soft pink Robloxian. Default smile face stays.
		desc.HeadColor = Color3.fromRGB(255, 220, 210)
		desc.TorsoColor = Color3.fromRGB(255, 130, 200)
		desc.LeftArmColor = Color3.fromRGB(255, 220, 210)
		desc.RightArmColor = Color3.fromRGB(255, 220, 210)
		desc.LeftLegColor = Color3.fromRGB(120, 80, 160)
		desc.RightLegColor = Color3.fromRGB(120, 80, 160)
	end)
	if model then
		return configureCharacter(
			model,
			parent,
			position,
			"FRIEND",
			maxHealth,
			Color3.fromRGB(255, 130, 200),
			"Friend",
			true
		)
	end
	return CharacterFactory._buildFriendFallback(parent, position, maxHealth)
end

local function newAnchoredFeature(parent: Instance, props: { [string]: any }): Part
	local p = Instance.new("Part")
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Anchored = true
	p.CanCollide = false
	p.Massless = true
	p.Parent = parent
	return p
end

-- Replaces the default smile decal with mean eyebrows + angry eyes + frown.
-- All features are anchored and attached to the head; configureCharacter's
-- whole-rig PivotTo will move them with the rest of the body.
local function applyAngryFace(model: Model)
	local head = model:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") then
		return
	end

	-- Drop the default face decal so the angry features read clearly.
	for _, child in head:GetChildren() do
		if child:IsA("Decal") and child.Face == Enum.NormalId.Front then
			child:Destroy()
		end
	end

	-- All features positioned in head's local frame and stamped into world space
	-- via head.CFrame so they sit on the front face wherever the head ends up.
	local faceColor = Color3.fromRGB(20, 16, 20)

	-- Slanted eyebrows (V-shape down-toward-nose).
	newAnchoredFeature(head, {
		Name = "BrowL",
		Size = Vector3.new(0.55, 0.16, 0.16),
		CFrame = head.CFrame * CFrame.new(-0.32, 0.32, -0.6) * CFrame.Angles(0, 0, math.rad(-22)),
		Color = faceColor,
		Material = Enum.Material.SmoothPlastic,
	})
	newAnchoredFeature(head, {
		Name = "BrowR",
		Size = Vector3.new(0.55, 0.16, 0.16),
		CFrame = head.CFrame * CFrame.new(0.32, 0.32, -0.6) * CFrame.Angles(0, 0, math.rad(22)),
		Color = faceColor,
		Material = Enum.Material.SmoothPlastic,
	})

	-- Eye whites + dark pupils.
	for _, side in { -1, 1 } do
		newAnchoredFeature(head, {
			Name = "EyeWhite",
			Size = Vector3.new(0.34, 0.28, 0.06),
			CFrame = head.CFrame * CFrame.new(side * 0.32, 0.05, -0.62),
			Color = Color3.fromRGB(255, 245, 235),
			Material = Enum.Material.SmoothPlastic,
		})
		newAnchoredFeature(head, {
			Name = "Pupil",
			Size = Vector3.new(0.18, 0.22, 0.05),
			CFrame = head.CFrame * CFrame.new(side * 0.32, 0.02, -0.66),
			Color = faceColor,
			Material = Enum.Material.SmoothPlastic,
		})
	end

	-- Frown: a small horizontal piece angled into a scowl.
	newAnchoredFeature(head, {
		Name = "Frown",
		Size = Vector3.new(0.55, 0.12, 0.12),
		CFrame = head.CFrame * CFrame.new(0, -0.32, -0.62),
		Color = faceColor,
		Material = Enum.Material.SmoothPlastic,
	})
	-- Tiny upturned tips at the corners of the frown for menace.
	newAnchoredFeature(head, {
		Name = "FrownTipL",
		Size = Vector3.new(0.16, 0.12, 0.12),
		CFrame = head.CFrame * CFrame.new(-0.34, -0.27, -0.62) * CFrame.Angles(0, 0, math.rad(35)),
		Color = faceColor,
		Material = Enum.Material.SmoothPlastic,
	})
	newAnchoredFeature(head, {
		Name = "FrownTipR",
		Size = Vector3.new(0.16, 0.12, 0.12),
		CFrame = head.CFrame * CFrame.new(0.34, -0.27, -0.62) * CFrame.Angles(0, 0, math.rad(-35)),
		Color = faceColor,
		Material = Enum.Material.SmoothPlastic,
	})
end

-- A few preset palettes for variety in the bystander crowd. Picked to read as
-- a diverse, friendly group without anyone matching FRIEND's signature pink.
local BYSTANDER_PALETTES = {
	{ -- teal hoodie
		head = Color3.fromRGB(245, 215, 180),
		torso = Color3.fromRGB(40, 160, 170),
		arm = Color3.fromRGB(40, 160, 170),
		leg = Color3.fromRGB(60, 60, 80),
	},
	{ -- yellow sweater
		head = Color3.fromRGB(220, 175, 145),
		torso = Color3.fromRGB(245, 200, 70),
		arm = Color3.fromRGB(245, 200, 70),
		leg = Color3.fromRGB(70, 50, 40),
	},
	{ -- purple jacket
		head = Color3.fromRGB(255, 220, 200),
		torso = Color3.fromRGB(120, 90, 200),
		arm = Color3.fromRGB(120, 90, 200),
		leg = Color3.fromRGB(40, 35, 60),
	},
	{ -- orange tee
		head = Color3.fromRGB(190, 140, 110),
		torso = Color3.fromRGB(245, 130, 60),
		arm = Color3.fromRGB(190, 140, 110),
		leg = Color3.fromRGB(50, 50, 70),
	},
	{ -- green tee
		head = Color3.fromRGB(225, 200, 175),
		torso = Color3.fromRGB(80, 180, 100),
		arm = Color3.fromRGB(225, 200, 175),
		leg = Color3.fromRGB(60, 50, 50),
	},
	{ -- light blue
		head = Color3.fromRGB(240, 215, 195),
		torso = Color3.fromRGB(120, 200, 240),
		arm = Color3.fromRGB(120, 200, 240),
		leg = Color3.fromRGB(60, 70, 90),
	},
}

function CharacterFactory.buildBystander(
	parent: Instance,
	position: Vector3,
	displayName: string?
): Model
	local palette = BYSTANDER_PALETTES[math.random(1, #BYSTANDER_PALETTES)]
	local model = tryCreateFromDescription(function(desc)
		desc.HeadColor = palette.head
		desc.TorsoColor = palette.torso
		desc.LeftArmColor = palette.arm
		desc.RightArmColor = palette.arm
		desc.LeftLegColor = palette.leg
		desc.RightLegColor = palette.leg
	end)
	local label = displayName or "BYSTANDER"
	if model then
		return configureCharacter(
			model,
			parent,
			position,
			label,
			100,
			palette.torso,
			"Bystander",
			true
		)
	end
	-- Fallback: reuse the friend procedural rig with bystander coloring tweaks.
	return CharacterFactory._buildFriendFallback(parent, position, 100)
end

function CharacterFactory.buildBully(parent: Instance, position: Vector3, maxHealth: number): Model
	local model = tryCreateFromDescription(function(desc)
		-- Dark, heavier-looking Robloxian.
		desc.HeadColor = Color3.fromRGB(180, 110, 90)
		desc.TorsoColor = Color3.fromRGB(140, 50, 50)
		desc.LeftArmColor = Color3.fromRGB(160, 70, 70)
		desc.RightArmColor = Color3.fromRGB(160, 70, 70)
		desc.LeftLegColor = Color3.fromRGB(50, 35, 50)
		desc.RightLegColor = Color3.fromRGB(50, 35, 50)
	end)
	if model then
		applyAngryFace(model)
		return configureCharacter(
			model,
			parent,
			position,
			"BULLY",
			maxHealth,
			Color3.fromRGB(230, 80, 80),
			"Bully",
			false
		)
	end
	return CharacterFactory._buildBullyFallback(parent, position, maxHealth)
end

-- ============================================================================
-- PROCEDURAL FALLBACKS (kept for if CreateHumanoidModelFromDescription fails)
-- ============================================================================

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

function CharacterFactory._buildFriendFallback(
	parent: Instance,
	position: Vector3,
	maxHealth: number
): Model
	local model = Instance.new("Model")
	model.Name = "FRIEND"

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
	model:SetAttribute("Invulnerable", true)
	model:SetAttribute("CharacterTag", "Friend")
	model.Parent = parent
	return model
end

function CharacterFactory._buildBullyFallback(
	parent: Instance,
	position: Vector3,
	maxHealth: number
): Model
	local model = Instance.new("Model")
	model.Name = "BULLY"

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
		Size = Vector3.new(2.4, 2.5, 1.2),
		CFrame = CFrame.new(position),
		Anchored = false,
		CanCollide = false,
		Color = Color3.fromRGB(180, 60, 70),
		Material = Enum.Material.Slate,
	})
	weldTo(hrp, torso)

	local head = newPart(model, {
		Name = "Head",
		Size = Vector3.new(1.6, 1.6, 1.6),
		CFrame = CFrame.new(position + Vector3.new(0, 2, 0)),
		Anchored = false,
		CanCollide = false,
		Color = Color3.fromRGB(220, 180, 180),
		Material = Enum.Material.SmoothPlastic,
		Shape = Enum.PartType.Ball,
	})
	weldTo(hrp, head)

	for _, side in { -1, 1 } do
		local eye = newPart(head, {
			Name = "Eye",
			Size = Vector3.new(0.3, 0.3, 0.15),
			CFrame = head.CFrame * CFrame.new(side * 0.35, 0.1, -0.7),
			Anchored = false,
			CanCollide = false,
			Color = Color3.fromRGB(20, 20, 20),
			Material = Enum.Material.Neon,
		})
		weldTo(head, eye)
	end

	local hum = Instance.new("Humanoid")
	hum.MaxHealth = maxHealth
	hum.Health = maxHealth
	hum.DisplayName = "BULLY"
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOn
	hum.Parent = model

	model.PrimaryPart = hrp
	model:SetAttribute("CharacterTag", "Bully")
	model.Parent = parent
	return model
end

return CharacterFactory
