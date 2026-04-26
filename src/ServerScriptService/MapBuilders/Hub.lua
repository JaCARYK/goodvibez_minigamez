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

-- Compass directions. The 4th cardinal slot (west, 270°) used to host BOT
-- HUNT; with that map gone, the slot now holds a "Quote of the Month" board
-- so the lobby reads as a curated 3-game rotation rather than 3 portals + a
-- gap.
local PORTAL_LAYOUT = {
	{ map = Maps.TOWER, angle = 0 },
	{ map = Maps.BLOCK_PARTY, angle = 90 },
	{ map = Maps.FEED, angle = 180 },
}
local QUOTE_BOARD_ANGLE = 270

export type HubRefs = {
	root: Folder,
	spawnCFrame: CFrame,
	portals: {
		[string]: { trigger: Part, plaque: Part, queueLabel: TextLabel, scoreLabel: TextLabel },
	},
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
		Common.newSurfaceLabel(pillar, "GOOD VIBEZ\nGAMEZ", face, Color3.fromRGB(255, 240, 100))
	end

	-- Warm point light on top of the pillar so the brand glows at night and
	-- the plaza has a clear focal point even when the sky is dim.
	local pillarLight = Instance.new("PointLight")
	pillarLight.Color = Color3.fromRGB(255, 235, 160)
	pillarLight.Brightness = 2.5
	pillarLight.Range = 60
	pillarLight.Parent = pillar

	-- Floating "PRESS [E]" hint above the pillar — persistent reminder for
	-- anyone who skipped the welcome screen.
	local hintAdornee = Common.newPart({
		Name = "HubHintAnchor",
		Size = Vector3.new(0.1, 0.1, 0.1),
		CFrame = CFrame.new(HUB_ORIGIN + Vector3.new(0, 18, 0)),
		Anchored = true,
		CanCollide = false,
		Transparency = 1,
		Parent = parent,
	}) :: Part
	Common.newBillboard(hintAdornee, "WALK TO ANY PORTAL · PRESS [E] TO PLAY", UDim2.new(0, 460, 0, 80), 0)

	-- Soft accent posts around the plaza ring so the floor has visible "lane"
	-- markers between portals. Eight short lit posts evenly spaced.
	for i = 0, 7 do
		local angle = math.rad(i * 45 + 22.5) -- offset 22.5° so posts sit between portal directions, not blocking them
		local r = PLAZA_RADIUS - 6
		local pos = HUB_ORIGIN + Vector3.new(math.cos(angle) * r, 1.5, math.sin(angle) * r)
		local post = Common.newPart({
			Name = "PlazaAccentPost",
			Size = Vector3.new(0.8, 3, 0.8),
			CFrame = CFrame.new(pos),
			Anchored = true,
			CanCollide = false,
			Material = Enum.Material.Neon,
			Color = Color3.fromHSV(i / 8, 0.6, 1),
			Parent = parent,
		}) :: Part
		local pl = Instance.new("PointLight")
		pl.Color = post.Color
		pl.Brightness = 1.5
		pl.Range = 10
		pl.Parent = post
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

local function buildPortal(
	parent: Folder,
	mapId: string,
	angle: number
): {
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

-- Per-portal hype signboard copy. Lives next to each arch and gives the
-- player a punchier read than the in-arch plaque (which is small + busy
-- with queue / high-score numbers). Tagline is one line of vibe; the body
-- is the actual "how to win" so newcomers don't have to guess.
local PORTAL_SIGN_COPY: { [string]: { tagline: string, body: string } } = {
	[Maps.TOWER] = {
		tagline = "GET OUT OF THE LOOP",
		body = "Climb past the algorithm. Dodge SHORTS, banners, and bait. Reach the top floor + hold the TOUCH GRASS pad 10s. First to grass wins.",
	},
	[Maps.BLOCK_PARTY] = {
		tagline = "DON'T LET THE TROLLS WIN",
		body = "Co-op. A FRIEND is being piled on. Vote on each pile-on as a team — kindly. Reassure the FRIEND, wave off the bullies. Most correct votes wins.",
	},
	[Maps.FEED] = {
		tagline = "TRUTH STICKS · HYPE FADES",
		body = "2-team paint territory. Throw paint at tiles. TRUTH paint is permanent; HYPE paint fades in 25s but splashes 5 tiles per throw. More tiles at time = win.",
	},
}

local function buildHypeSign(parent: Folder, mapId: string, archAngle: number)
	local copy = PORTAL_SIGN_COPY[mapId]
	if not copy then
		return
	end
	local meta = Maps.META[mapId]
	-- Sit the sign 14 studs to the right of the arch (clockwise around the
	-- plaza). Same angle as the portal plus a tangential offset.
	local archCenter = HUB_ORIGIN + angleOffset(archAngle, PORTAL_DISTANCE)
	local tangent = Vector3.new(-math.sin(math.rad(archAngle)), 0, math.cos(math.rad(archAngle)))
	local signCenter = archCenter + tangent * 14 + Vector3.new(0, 0, 0)

	-- Post + slab (slab faces the plaza center so players read it as they
	-- approach). Slab has a SurfaceGui on the inward face.
	local facing = (HUB_ORIGIN - signCenter)
	facing = Vector3.new(facing.X, 0, facing.Z).Unit
	local slabCF =
		CFrame.lookAt(signCenter + Vector3.new(0, 8, 0), signCenter + facing + Vector3.new(0, 8, 0))
	local slab = Common.newPart({
		Name = "HypeSign_" .. mapId,
		Size = Vector3.new(14, 9, 0.5),
		CFrame = slabCF,
		Anchored = true,
		CanCollide = false,
		Material = Enum.Material.SmoothPlastic,
		Color = Color3.fromRGB(20, 18, 32),
		Parent = parent,
	}) :: Part

	-- Decorative posts so the slab reads like a real signboard.
	local postSize = Vector3.new(0.6, 8, 0.6)
	local right = slabCF.RightVector
	for _, side in { -1, 1 } do
		Common.newPart({
			Name = "HypeSignPost",
			Size = postSize,
			CFrame = CFrame.new(signCenter + right * (6 * side) + Vector3.new(0, 4, 0)),
			Anchored = true,
			CanCollide = false,
			Material = Enum.Material.Metal,
			Color = Color3.fromRGB(120, 110, 140),
			Parent = parent,
		})
	end

	local sg = Instance.new("SurfaceGui")
	-- Slab's CFrame.lookAt points its -Z toward the plaza, so Front face is
	-- the plaza-facing side. (Was Back; the text was rendering away from the
	-- plaza, which is why everyone saw the blank back of the slab.)
	sg.Face = Enum.NormalId.Front
	sg.LightInfluence = 0
	sg.PixelsPerStud = 50
	sg.Parent = slab

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.Position = UDim2.fromScale(0.04, 0.04)
	titleLabel.Size = UDim2.fromScale(0.92, 0.22)
	titleLabel.Text = meta.title
	titleLabel.TextColor3 = meta.color
	titleLabel.TextScaled = true
	titleLabel.Font = Enum.Font.LuckiestGuy
	titleLabel.TextStrokeTransparency = 0
	titleLabel.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	titleLabel.Parent = sg

	local taglineLabel = Instance.new("TextLabel")
	taglineLabel.BackgroundTransparency = 1
	taglineLabel.Position = UDim2.fromScale(0.04, 0.27)
	taglineLabel.Size = UDim2.fromScale(0.92, 0.13)
	taglineLabel.Text = "“" .. copy.tagline .. "”"
	taglineLabel.TextColor3 = Color3.fromRGB(255, 240, 200)
	taglineLabel.TextScaled = true
	taglineLabel.Font = Enum.Font.GothamBlack
	taglineLabel.Parent = sg

	local howLabel = Instance.new("TextLabel")
	howLabel.BackgroundTransparency = 1
	howLabel.Position = UDim2.fromScale(0.04, 0.43)
	howLabel.Size = UDim2.fromScale(0.92, 0.08)
	howLabel.Text = "HOW TO WIN"
	howLabel.TextColor3 = Color3.fromRGB(255, 220, 80)
	howLabel.TextScaled = true
	howLabel.Font = Enum.Font.LuckiestGuy
	howLabel.TextXAlignment = Enum.TextXAlignment.Left
	howLabel.Parent = sg

	local bodyLabel = Instance.new("TextLabel")
	bodyLabel.BackgroundTransparency = 1
	bodyLabel.Position = UDim2.fromScale(0.04, 0.52)
	bodyLabel.Size = UDim2.fromScale(0.92, 0.34)
	bodyLabel.Text = copy.body
	bodyLabel.TextColor3 = Color3.fromRGB(220, 220, 235)
	bodyLabel.TextScaled = true
	bodyLabel.TextWrapped = true
	bodyLabel.Font = Enum.Font.Gotham
	bodyLabel.TextXAlignment = Enum.TextXAlignment.Left
	bodyLabel.TextYAlignment = Enum.TextYAlignment.Top
	bodyLabel.Parent = sg

	local pressLabel = Instance.new("TextLabel")
	pressLabel.BackgroundTransparency = 1
	pressLabel.Position = UDim2.fromScale(0.04, 0.88)
	pressLabel.Size = UDim2.fromScale(0.92, 0.1)
	pressLabel.Text = "→ STEP UNDER THE ARCH · PRESS [E] TO QUEUE"
	pressLabel.TextColor3 = meta.color
	pressLabel.TextScaled = true
	pressLabel.Font = Enum.Font.GothamBold
	pressLabel.Parent = sg
end

local function buildQuoteBoard(parent: Folder, angle: number)
	local center = HUB_ORIGIN + angleOffset(angle, PORTAL_DISTANCE)
	local facing = (HUB_ORIGIN - center)
	facing = Vector3.new(facing.X, 0, facing.Z).Unit

	-- Tall stone slab — reads as a memorial / quote stone, not a portal.
	local slabHeight = 22
	local slabWidth = 16
	local slabCF = CFrame.lookAt(
		center + Vector3.new(0, slabHeight / 2, 0),
		center + facing + Vector3.new(0, slabHeight / 2, 0)
	)
	local slab = Common.newPart({
		Name = "QuoteOfTheMonth",
		Size = Vector3.new(slabWidth, slabHeight, 0.8),
		CFrame = slabCF,
		Anchored = true,
		CanCollide = true,
		Material = Enum.Material.Slate,
		Color = Color3.fromRGB(40, 38, 56),
		Parent = parent,
	}) :: Part

	-- Bordering frame around the slab so it doesn't read as a portal plaque.
	local frameThickness = 0.6
	local frameOffsets = {
		{
			Vector3.new(0, slabHeight / 2 + frameThickness / 2, 0),
			Vector3.new(slabWidth, frameThickness, 0.9),
		},
		{
			Vector3.new(0, -slabHeight / 2 - frameThickness / 2, 0),
			Vector3.new(slabWidth, frameThickness, 0.9),
		},
		{
			Vector3.new(-slabWidth / 2 - frameThickness / 2, 0, 0),
			Vector3.new(frameThickness, slabHeight + frameThickness * 2, 0.9),
		},
		{
			Vector3.new(slabWidth / 2 + frameThickness / 2, 0, 0),
			Vector3.new(frameThickness, slabHeight + frameThickness * 2, 0.9),
		},
	}
	for _, off in frameOffsets do
		Common.newPart({
			Name = "QuoteFrame",
			Size = off[2],
			CFrame = slabCF * CFrame.new(off[1]),
			Anchored = true,
			CanCollide = false,
			Material = Enum.Material.Metal,
			Color = Color3.fromRGB(255, 220, 80),
			Parent = parent,
		})
	end

	local sg = Instance.new("SurfaceGui")
	-- Slab CFrame.lookAt points -Z toward plaza → Front is the readable side.
	sg.Face = Enum.NormalId.Front
	sg.LightInfluence = 0
	sg.PixelsPerStud = 50
	sg.Parent = slab

	local headerLabel = Instance.new("TextLabel")
	headerLabel.BackgroundTransparency = 1
	headerLabel.Position = UDim2.fromScale(0.05, 0.05)
	headerLabel.Size = UDim2.fromScale(0.9, 0.07)
	headerLabel.Text = "QUOTE OF THE MONTH"
	headerLabel.TextColor3 = Color3.fromRGB(255, 220, 80)
	headerLabel.TextScaled = true
	headerLabel.Font = Enum.Font.LuckiestGuy
	headerLabel.Parent = sg

	local divider = Instance.new("Frame")
	divider.AnchorPoint = Vector2.new(0.5, 0)
	divider.Position = UDim2.fromScale(0.5, 0.13)
	divider.Size = UDim2.fromScale(0.7, 0.005)
	divider.BackgroundColor3 = Color3.fromRGB(255, 220, 80)
	divider.BorderSizePixel = 0
	divider.Parent = sg

	local quoteLabel = Instance.new("TextLabel")
	quoteLabel.BackgroundTransparency = 1
	quoteLabel.Position = UDim2.fromScale(0.07, 0.2)
	quoteLabel.Size = UDim2.fromScale(0.86, 0.42)
	quoteLabel.Text = "“Be the change\nyou wish to see\nin the world.”"
	quoteLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	quoteLabel.TextScaled = true
	quoteLabel.TextWrapped = true
	quoteLabel.Font = Enum.Font.GothamBlack
	quoteLabel.TextStrokeTransparency = 0.3
	quoteLabel.Parent = sg

	local attribLabel = Instance.new("TextLabel")
	attribLabel.BackgroundTransparency = 1
	attribLabel.Position = UDim2.fromScale(0.05, 0.66)
	attribLabel.Size = UDim2.fromScale(0.9, 0.08)
	attribLabel.Text = "— MAHATMA GANDHI"
	attribLabel.TextColor3 = Color3.fromRGB(255, 220, 80)
	attribLabel.TextScaled = true
	attribLabel.Font = Enum.Font.LuckiestGuy
	attribLabel.Parent = sg

	local themeLabel = Instance.new("TextLabel")
	themeLabel.BackgroundTransparency = 1
	themeLabel.Position = UDim2.fromScale(0.07, 0.78)
	themeLabel.Size = UDim2.fromScale(0.86, 0.16)
	themeLabel.Text =
		"On kindness, civility, and how we treat each other — online and off. The whole point of these games."
	themeLabel.TextColor3 = Color3.fromRGB(200, 200, 220)
	themeLabel.TextScaled = true
	themeLabel.TextWrapped = true
	themeLabel.Font = Enum.Font.GothamMedium
	themeLabel.Parent = sg
end

function Hub.build(workspaceFolder: Folder): HubRefs
	local root = Instance.new("Folder")
	root.Name = "HubMap"
	root.Parent = workspaceFolder

	buildPlaza(root)

	local portals = {}
	for _, entry in PORTAL_LAYOUT do
		portals[entry.map] = buildPortal(root, entry.map, entry.angle)
		buildHypeSign(root, entry.map, entry.angle)
	end

	-- 4th cardinal slot: Quote of the Month board (replaces the old BOT HUNT
	-- portal). Same radial distance so the lobby still reads as a 4-point
	-- compass — three games + one curated quote stone.
	buildQuoteBoard(root, QUOTE_BOARD_ANGLE)

	-- Spawn point: HRP center 5 studs above the plaza surface so feet land cleanly
	-- on the floor (R15 character feet are ~3 studs below HRP center).
	local spawnCFrame = CFrame.new(HUB_ORIGIN + Vector3.new(0, 5, 0))

	-- A real SpawnLocation, oversized so even a sloppy spawn lands on the plaza.
	local spawn = Common.newPart({
		ClassName = "SpawnLocation",
		Name = "HubSpawn",
		Size = Vector3.new(20, 1, 20),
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

	-- Safety net: a wide invisible plate far below the plaza catches anyone who
	-- somehow falls off, plus a Touched hook teleports them back. Belt + braces.
	local catcher = Common.newPart({
		Name = "HubFallCatcher",
		Size = Vector3.new(4000, 4, 4000),
		CFrame = CFrame.new(HUB_ORIGIN + Vector3.new(0, -200, 0)),
		Anchored = true,
		CanCollide = false,
		Material = Enum.Material.Neon,
		Color = Color3.fromRGB(80, 30, 50),
		Transparency = 0.9,
		Parent = root,
	}) :: Part
	catcher.Touched:Connect(function(part)
		local model = part:FindFirstAncestorOfClass("Model")
		local hum = model and model:FindFirstChildOfClass("Humanoid")
		local hrp = model and model:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hum and hrp then
			hrp.CFrame = CFrame.new(HUB_ORIGIN + Vector3.new(0, 6, 0))
		end
	end)

	return {
		root = root,
		spawnCFrame = spawnCFrame,
		portals = portals,
	}
end

return Hub
