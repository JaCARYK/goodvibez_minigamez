--!strict
-- Hub world builder. Plaza + 4 themed portal arches + spawn point + score plaques.
-- Returns a table of references the HubService uses to wire portal logic.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local Common = require(script.Parent:WaitForChild("Common"))

local Hub = {}

local HUB_ORIGIN = Maps.ZONE_ORIGINS[Maps.HUB]
local PLAZA_RADIUS = 60
local PORTAL_DISTANCE = 50

-- Compass directions for the 4 portals (north, east, south, west).
local PORTAL_LAYOUT = {
	{ map = Maps.TOWER, angle = 0 },
	{ map = Maps.BLOCK_PARTY, angle = 90 },
	{ map = Maps.FEED, angle = 180 },
	{ map = Maps.BOT_HUNT, angle = 270 },
}

export type HubRefs = {
	root: Folder,
	spawnCFrame: CFrame,
	portals: { [string]: { trigger: Part, plaque: Part, queueLabel: TextLabel, scoreLabel: TextLabel } },
}

local function angleOffset(angleDeg: number, distance: number): Vector3
	local rad = math.rad(angleDeg)
	return Vector3.new(math.cos(rad) * distance, 0, math.sin(rad) * distance)
end

local function buildPlaza(parent: Folder)
	-- Floor disc.
	Common.makePlatform(
		parent,
		CFrame.new(HUB_ORIGIN + Vector3.new(0, -1, 0)),
		Vector3.new(PLAZA_RADIUS * 2, 2, PLAZA_RADIUS * 2),
		Color3.fromRGB(40, 36, 60),
		Enum.Material.SmoothPlastic
	)
	-- Inner ring (slightly elevated).
	Common.makePlatform(
		parent,
		CFrame.new(HUB_ORIGIN + Vector3.new(0, 0, 0)),
		Vector3.new(20, 0.5, 20),
		Color3.fromRGB(255, 220, 80),
		Enum.Material.Neon
	)

	-- Center pillar with the game name.
	local pillar = Common.makePlatform(
		parent,
		CFrame.new(HUB_ORIGIN + Vector3.new(0, 6, 0)),
		Vector3.new(8, 12, 8),
		Color3.fromRGB(80, 60, 120),
		Enum.Material.Slate
	)
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back, Enum.NormalId.Left, Enum.NormalId.Right } do
		Common.newSurfaceLabel(pillar, "TOUCH\nGRASS", face, Color3.fromRGB(255, 240, 100))
	end

	-- Skybox-ish ring of decorative cubes for atmosphere.
	for i = 0, 35 do
		local angle = math.rad(i * 10)
		local r = PLAZA_RADIUS + 15
		local pos = HUB_ORIGIN + Vector3.new(math.cos(angle) * r, math.random(2, 14), math.sin(angle) * r)
		local color = Color3.fromHSV(i / 36, 0.7, 0.9)
		Common.makePlatform(
			parent,
			CFrame.new(pos) * CFrame.Angles(0, angle, 0),
			Vector3.new(4, math.random(6, 18), 4),
			color,
			Enum.Material.Neon
		)
	end
end

local function buildPortal(parent: Folder, mapId: string, angle: number): {
	trigger: Part,
	plaque: Part,
	queueLabel: TextLabel,
	scoreLabel: TextLabel,
}
	local meta = Maps.META[mapId]
	if not meta then
		error("Hub: no meta for map " .. mapId)
	end

	local center = HUB_ORIGIN + angleOffset(angle, PORTAL_DISTANCE)
	-- Face inward so the player walks under the arch from the center.
	local facing = (HUB_ORIGIN - center).Unit
	local archCF = CFrame.lookAt(center, center + facing)

	local archGroup = Instance.new("Folder")
	archGroup.Name = "Portal_" .. mapId
	archGroup.Parent = parent

	-- Arch (big colored gateway).
	local archWidth, archHeight = 22, 22
	local pillarThickness = 3

	-- Place the two pillars perpendicular to the inward-facing direction.
	local right = archCF.RightVector
	local leftPillarPos = center + right * (archWidth / 2) + Vector3.new(0, archHeight / 2, 0)
	local rightPillarPos = center - right * (archWidth / 2) + Vector3.new(0, archHeight / 2, 0)

	Common.makePlatform(
		archGroup,
		CFrame.new(leftPillarPos),
		Vector3.new(pillarThickness, archHeight, pillarThickness),
		meta.color,
		Enum.Material.Neon
	)
	Common.makePlatform(
		archGroup,
		CFrame.new(rightPillarPos),
		Vector3.new(pillarThickness, archHeight, pillarThickness),
		meta.color,
		Enum.Material.Neon
	)

	-- Top crossbar with the map title surface label.
	local topPart = Common.makePlatform(
		archGroup,
		CFrame.new(center + Vector3.new(0, archHeight + 1, 0)) * (archCF - archCF.Position),
		Vector3.new(archWidth + pillarThickness, 4, 4),
		meta.color,
		Enum.Material.Neon
	)
	Common.newSurfaceLabel(topPart, meta.title, Enum.NormalId.Front, Color3.fromRGB(20, 20, 30))
	Common.newSurfaceLabel(topPart, meta.title, Enum.NormalId.Back, Color3.fromRGB(20, 20, 30))

	-- The portal plane — a translucent shimmering wall that the player walks through.
	local plane = Common.newPart({
		Name = "PortalPlane",
		Size = Vector3.new(archWidth - pillarThickness, archHeight - 2, 0.4),
		CFrame = CFrame.new(center + Vector3.new(0, archHeight / 2, 0)) * (archCF - archCF.Position),
		Anchored = true,
		CanCollide = false,
		Material = Enum.Material.ForceField,
		Color = meta.color,
		Transparency = 0.4,
		Parent = archGroup,
	})

	-- Trigger zone — invisible part players touch to queue.
	local trigger = Common.newPart({
		Name = "PortalTrigger",
		Size = Vector3.new(archWidth - pillarThickness, archHeight - 2, 6),
		CFrame = CFrame.new(center + Vector3.new(0, archHeight / 2, 0)) * (archCF - archCF.Position),
		Anchored = true,
		CanCollide = false,
		Transparency = 1,
		Parent = archGroup,
	}) :: Part
	trigger:SetAttribute("MapId", mapId)

	-- Plaque on the inward side showing queue count + high score.
	local plaque = Common.makePlatform(
		archGroup,
		CFrame.new(center - facing * 8) * (archCF - archCF.Position),
		Vector3.new(14, 8, 0.5),
		Color3.fromRGB(20, 18, 30),
		Enum.Material.SmoothPlastic
	)

	local plaqueGui = Instance.new("SurfaceGui")
	plaqueGui.Face = Enum.NormalId.Back
	plaqueGui.LightInfluence = 0
	plaqueGui.PixelsPerStud = 50
	plaqueGui.Parent = plaque

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.Position = UDim2.fromScale(0, 0)
	titleLabel.Size = UDim2.fromScale(1, 0.32)
	titleLabel.Text = meta.title
	titleLabel.TextColor3 = meta.color
	titleLabel.TextScaled = true
	titleLabel.Font = Enum.Font.LuckiestGuy
	titleLabel.Parent = plaqueGui

	local subtitleLabel = Instance.new("TextLabel")
	subtitleLabel.BackgroundTransparency = 1
	subtitleLabel.Position = UDim2.fromScale(0, 0.32)
	subtitleLabel.Size = UDim2.fromScale(1, 0.14)
	subtitleLabel.Text = meta.subtitle
	subtitleLabel.TextColor3 = Color3.fromRGB(220, 220, 235)
	subtitleLabel.TextScaled = true
	subtitleLabel.Font = Enum.Font.GothamBold
	subtitleLabel.Parent = plaqueGui

	local blurbLabel = Instance.new("TextLabel")
	blurbLabel.BackgroundTransparency = 1
	blurbLabel.Position = UDim2.fromScale(0.04, 0.46)
	blurbLabel.Size = UDim2.fromScale(0.92, 0.2)
	blurbLabel.Text = meta.blurb
	blurbLabel.TextColor3 = Color3.fromRGB(200, 200, 210)
	blurbLabel.TextScaled = true
	blurbLabel.TextWrapped = true
	blurbLabel.Font = Enum.Font.Gotham
	blurbLabel.Parent = plaqueGui

	local queueLabel = Instance.new("TextLabel")
	queueLabel.Name = "Queue"
	queueLabel.BackgroundTransparency = 1
	queueLabel.Position = UDim2.fromScale(0, 0.7)
	queueLabel.Size = UDim2.fromScale(1, 0.14)
	queueLabel.Text = "0 QUEUED"
	queueLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	queueLabel.TextScaled = true
	queueLabel.Font = Enum.Font.LuckiestGuy
	queueLabel.Parent = plaqueGui

	local scoreLabel = Instance.new("TextLabel")
	scoreLabel.Name = "HighScore"
	scoreLabel.BackgroundTransparency = 1
	scoreLabel.Position = UDim2.fromScale(0, 0.84)
	scoreLabel.Size = UDim2.fromScale(1, 0.14)
	scoreLabel.Text = "BEST: —"
	scoreLabel.TextColor3 = Color3.fromRGB(255, 220, 80)
	scoreLabel.TextScaled = true
	scoreLabel.Font = Enum.Font.GothamBold
	scoreLabel.Parent = plaqueGui

	return {
		trigger = trigger,
		plaque = plaque,
		queueLabel = queueLabel,
		scoreLabel = scoreLabel,
	}
end

function Hub.build(workspaceFolder: Folder): HubRefs
	local root = Instance.new("Folder")
	root.Name = "HubMap"
	root.Parent = workspaceFolder

	buildPlaza(root)

	local portals = {}
	for _, entry in PORTAL_LAYOUT do
		portals[entry.map] = buildPortal(root, entry.map, entry.angle)
	end

	-- Spawn point at center of plaza, slightly above the ground.
	local spawnCFrame = CFrame.new(HUB_ORIGIN + Vector3.new(0, 12, 0))

	-- A real SpawnLocation for the default Roblox spawn flow.
	local spawn = Common.newPart({
		ClassName = "SpawnLocation",
		Name = "HubSpawn",
		Size = Vector3.new(12, 1, 12),
		CFrame = CFrame.new(HUB_ORIGIN + Vector3.new(0, 0.5, 0)),
		Anchored = true,
		CanCollide = true,
		Material = Enum.Material.Neon,
		Color = Color3.fromRGB(255, 220, 80),
		TopSurface = Enum.SurfaceType.Smooth,
		Parent = root,
	}) :: SpawnLocation
	spawn.Neutral = true
	spawn.Enabled = true

	return {
		root = root,
		spawnCFrame = spawnCFrame,
		portals = portals,
	}
end

return Hub
