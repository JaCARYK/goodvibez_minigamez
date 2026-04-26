--!strict
-- Tower map builder. Vertical climb through 6 "app" floors to the TOUCH GRASS pad.
-- Returns refs the TowerService uses to drive hazards + win condition.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local Common = require(script.Parent:WaitForChild("Common"))

local Tower = {}

local ORIGIN = Maps.ZONE_ORIGINS[Maps.TOWER]

export type TowerRefs = {
	root: Folder,
	spawnCFrame: CFrame,
	capturePad: Part,
	floors: { Part },
	hazardZones: { CFrame }, -- spawn cframes for falling hazard objects
	fallCatcher: Part, -- big plate below the tower; touching it teleports back to spawn
	-- Banner panels around the NOTIFICATIONS floor. Tower gameplay flips them
	-- on/off (CanCollide + Transparency) on a periodic thread so they pop up
	-- and physically block the path.
	notificationBanners: { Part },
	-- SHORTS floor "blackhole" centerpoint (XZ at the kill-core) and the kill
	-- radius around it. Tower gameplay reads these to apply inward gravity +
	-- the insta-kill check.
	shortsCenter: Vector3,
	shortsKillRadius: number,
}

local FLOOR_HEIGHT = 32
local FLOOR_RADIUS = 22
-- Number of parkour pads between each pair of floors. Tuned together with the
-- 180° spiral geometry below so the per-step horizontal AND vertical gaps both
-- stay well inside Roblox's default jump envelope (~7.5 studs vertical, ~10
-- studs horizontal). Going stingy here is what made the climb impossible — the
-- old 4-step layout left ~8-stud vertical gaps you basically can't clear.
local STEPS_PER_FLOOR = 12
-- Steps spiral at this radius — generously OUTSIDE the floor's footprint so
-- the floor above never overhangs a player standing on a high step. The old
-- value (FLOOR_RADIUS + 2) put the inner edge of each pad UNDER the next floor;
-- on the upper steps the floor was at head-height and players got stuck.
local STEP_RADIUS = FLOOR_RADIUS + 8
local STEP_SIZE = Vector3.new(10, 1, 10)
-- The last step is a wide LANDING that overlaps the floor edge at the floor's
-- top height, so the climb ends with a smooth walk-on instead of a final leap.
-- The landing is wide enough to bridge from the spiral comfortably.
local LANDING_RADIUS = FLOOR_RADIUS - 1
local LANDING_SIZE = Vector3.new(14, 1, 14)

-- Theme metadata for each floor. Bottom up.
local FLOORS = {
	{
		name = "SPAWN",
		color = Color3.fromRGB(60, 50, 90),
		material = Enum.Material.SmoothPlastic,
		hazards = false,
	},
	{
		name = "SHORTS",
		color = Color3.fromRGB(255, 80, 130),
		material = Enum.Material.Neon,
		hazards = false,
	},
	{
		name = "COMMENTS",
		color = Color3.fromRGB(80, 90, 110),
		material = Enum.Material.Slate,
		hazards = true,
	},
	{
		-- Notifications are now press-E-to-ignore obstacles, not a hazard
		-- floor — the falling emoji hate stays on COMMENTS only.
		name = "NOTIFICATIONS",
		color = Color3.fromRGB(230, 60, 60),
		material = Enum.Material.Neon,
		hazards = false,
	},
	-- REELS removed — the climb now goes COMMENTS → NOTIFICATIONS → GRASS.
	{
		name = "GRASS",
		color = Color3.fromRGB(100, 220, 90),
		material = Enum.Material.Grass,
		hazards = false,
	},
}

local function buildFloor(parent: Folder, index: number): Part
	local data = FLOORS[index]
	local height = (index - 1) * FLOOR_HEIGHT
	local center = ORIGIN + Vector3.new(0, height, 0)

	-- Central platform (a hexagonal-ish shape using a single big slab is fine).
	local floor = Common.makePlatform(
		parent,
		CFrame.new(center),
		Vector3.new(FLOOR_RADIUS * 2, 2, FLOOR_RADIUS * 2),
		data.color,
		data.material
	) :: Part
	floor.Name = "Floor_" .. data.name

	-- Floor label spinning above the platform.
	local labelPost = Common.makePlatform(
		parent,
		CFrame.new(center + Vector3.new(0, 1, 0)),
		Vector3.new(FLOOR_RADIUS * 2 - 4, 0.4, FLOOR_RADIUS * 2 - 4),
		data.color,
		Enum.Material.Neon
	)
	labelPost.Transparency = 0.7

	for _, face in { Enum.NormalId.Top } do
		Common.newSurfaceLabel(labelPost, data.name, face, Color3.fromRGB(20, 20, 30))
	end

	-- Parkour spiral leading up to the next floor. The first 11 pads wrap
	-- around the floor's outer edge at STEP_RADIUS — well clear of the next
	-- floor's footprint so a player on any high step has clean head-room.
	-- The 12th pad is a wide LANDING right at the floor edge, sitting at the
	-- floor's top height, so the climb ends with a smooth walk-on instead of
	-- a final leap. Each non-landing gap is ~7 studs horizontal × ~2.5 studs
	-- vertical — well inside the standing-jump envelope.
	if index < #FLOORS then
		local rise = FLOOR_HEIGHT
		local angleStart = math.rad(index * 30)
		local angleSpan = math.rad(180)
		local stepColor = data.color:Lerp(Color3.fromRGB(255, 255, 255), 0.4)
		local landingColor = data.color:Lerp(Color3.fromRGB(255, 255, 255), 0.6)
		local floorTopY = height + 1 -- floor center + half height (2/2 = 1)
		local nextFloorTopY = (index * FLOOR_HEIGHT) + 1
		for s = 0, STEPS_PER_FLOOR - 1 do
			local isLanding = s == STEPS_PER_FLOOR - 1
			local tAngle = (STEPS_PER_FLOOR > 1) and (s / (STEPS_PER_FLOOR - 1)) or 0
			local angle = angleStart + angleSpan * tAngle
			if isLanding then
				-- Landing pad sits flush with the next floor's top so the
				-- player walks straight from the staircase onto the floor.
				-- The pad is lifted by a tiny 0.05-stud bump above the floor
				-- surface — that's just enough to keep the top + bottom faces
				-- from being coplanar with the floor's faces (which caused the
				-- flicker / z-fight) without making the step-onto-floor feel
				-- noticeable.
				local stepCenter = ORIGIN
					+ Vector3.new(
						math.cos(angle) * LANDING_RADIUS,
						nextFloorTopY - LANDING_SIZE.Y / 2 + 0.05,
						math.sin(angle) * LANDING_RADIUS
					)
				Common.makePlatform(
					parent,
					CFrame.new(stepCenter),
					LANDING_SIZE,
					landingColor,
					Enum.Material.SmoothPlastic
				)
			else
				local tHeight = (s + 1) / (STEPS_PER_FLOOR + 1)
				local stepCenter = ORIGIN
					+ Vector3.new(
						math.cos(angle) * STEP_RADIUS,
						floorTopY + rise * tHeight,
						math.sin(angle) * STEP_RADIUS
					)
				Common.makePlatform(
					parent,
					CFrame.new(stepCenter),
					STEP_SIZE,
					stepColor,
					Enum.Material.SmoothPlastic
				)
			end
		end
	end

	return floor
end

-- ── Per-floor decoration ────────────────────────────────────────────────────

-- SHORTS floor: a "blackhole" pillar in the center with two animated phone
-- feeds (one bigger, one smaller, on opposite faces) and a glowing kill-core
-- the player must avoid being dragged into.

local SHORTS_KILL_RADIUS = 4
local SHORTS_BIG_PHONE_SIZE = Vector3.new(9, 16, 0.7)

-- Fake content pool for the scrolling feed.
local THUMB_TITLES = {
	"POV YOU FORGOT",
	"WAIT FOR IT...",
	"DAY 1 OF NOT",
	"SIGMA RULES",
	"RATING MY EX",
	"SECRET LIFE HACK",
	"THIS WILL FIX YOU",
	"L+RATIO",
	"BREAKING NEWS",
	"10/10 RECIPE",
	"NOBODY ASKED",
	"WHO ELSE",
	"INSANE TRICK",
	"DAILY VLOG",
	"CAUGHT IN 4K",
	"REPLY GUYS",
}
local THUMB_USERNAMES = {
	"@user_4837",
	"@vibechecker",
	"@sigma.king",
	"@scrolltrap",
	"@dailyposter",
	"@viral.guy",
	"@mainchar",
	"@yourdaily",
	"@notme",
	"@bigfeed",
	"@trendsetter",
	"@chronically.online",
}
local THUMB_PALETTE = {
	Color3.fromRGB(255, 60, 130),
	Color3.fromRGB(80, 200, 255),
	Color3.fromRGB(255, 200, 60),
	Color3.fromRGB(180, 100, 255),
	Color3.fromRGB(120, 230, 100),
	Color3.fromRGB(255, 130, 80),
	Color3.fromRGB(80, 240, 200),
	Color3.fromRGB(255, 90, 200),
}

local function pick<T>(list: { T }): T
	return list[math.random(1, #list)]
end

local function randomEngagement(): string
	local k = math.random(1, 999)
	local d = math.random(0, 9)
	local comments = math.random(10, 999)
	return string.format("  ❤ %d.%dK    💬 %d", k, d, comments)
end

local function buildThumbnailContent(thumb: Frame)
	local userBar = Instance.new("TextLabel")
	userBar.Name = "User"
	userBar.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	userBar.BackgroundTransparency = 0.4
	userBar.BorderSizePixel = 0
	userBar.Position = UDim2.fromScale(0, 0)
	userBar.Size = UDim2.fromScale(1, 0.18)
	userBar.Text = "  " .. pick(THUMB_USERNAMES)
	userBar.TextColor3 = Color3.fromRGB(255, 255, 255)
	userBar.TextScaled = true
	userBar.Font = Enum.Font.GothamBold
	userBar.TextXAlignment = Enum.TextXAlignment.Left
	userBar.TextStrokeTransparency = 0.5
	userBar.Parent = thumb

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.AnchorPoint = Vector2.new(0.5, 0.5)
	title.Position = UDim2.fromScale(0.5, 0.5)
	title.Size = UDim2.fromScale(0.92, 0.5)
	title.Text = pick(THUMB_TITLES)
	title.TextColor3 = Color3.fromRGB(255, 255, 255)
	title.TextScaled = true
	title.Font = Enum.Font.LuckiestGuy
	title.TextStrokeTransparency = 0
	title.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	title.TextWrapped = true
	title.Parent = thumb

	local engage = Instance.new("TextLabel")
	engage.Name = "Engage"
	engage.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	engage.BackgroundTransparency = 0.4
	engage.BorderSizePixel = 0
	engage.AnchorPoint = Vector2.new(0, 1)
	engage.Position = UDim2.fromScale(0, 1)
	engage.Size = UDim2.fromScale(1, 0.18)
	engage.Text = randomEngagement()
	engage.TextColor3 = Color3.fromRGB(255, 255, 255)
	engage.TextScaled = true
	engage.Font = Enum.Font.GothamBold
	engage.TextXAlignment = Enum.TextXAlignment.Left
	engage.TextStrokeTransparency = 0.5
	engage.Parent = thumb
end

local function randomizeThumbnail(thumb: Frame)
	thumb.BackgroundColor3 = pick(THUMB_PALETTE)
	local user = thumb:FindFirstChild("User") :: TextLabel?
	local title = thumb:FindFirstChild("Title") :: TextLabel?
	local engage = thumb:FindFirstChild("Engage") :: TextLabel?
	if user then
		user.Text = "  " .. pick(THUMB_USERNAMES)
	end
	if title then
		title.Text = pick(THUMB_TITLES)
	end
	if engage then
		engage.Text = randomEngagement()
	end
end

local function buildPhoneScreen(host: Part, face: Enum.NormalId): { Frame }
	local sg = Instance.new("SurfaceGui")
	sg.Face = face
	sg.LightInfluence = 0
	sg.PixelsPerStud = 60
	sg.AlwaysOnTop = false
	sg.Parent = host

	-- Stripped down to JUST the scrolling feed — no status bar, no nav dock,
	-- no gap between thumbnails. The animation alone sells the "this is a
	-- phone showing shorts" read; the chrome was just dead weight.
	local feed = Instance.new("Frame")
	feed.Size = UDim2.fromScale(1, 1)
	feed.BackgroundColor3 = Color3.fromRGB(15, 12, 25)
	feed.BorderSizePixel = 0
	feed.ClipsDescendants = true
	feed.Parent = sg

	local THUMB_COUNT = 6
	local THUMB_HEIGHT = 0.42 -- in feed-relative scale
	local thumbs: { Frame } = {}
	for i = 1, THUMB_COUNT do
		local thumb = Instance.new("Frame")
		thumb.Name = "Thumb_" .. i
		-- No gap so adjacent thumbnails butt against each other and no dark
		-- background bleeds through between them.
		thumb.Size = UDim2.fromScale(1, THUMB_HEIGHT)
		thumb.Position = UDim2.fromScale(0, (i - 1) * THUMB_HEIGHT)
		thumb.BackgroundColor3 = pick(THUMB_PALETTE)
		thumb.BorderSizePixel = 0
		thumb.Parent = feed
		buildThumbnailContent(thumb)
		table.insert(thumbs, thumb)
	end

	return thumbs
end

local function startScreenAnimation(thumbs: { Frame }, scrollSpeed: number)
	-- Frenetic auto-scroll: each thumbnail's Y-position decreases each tick.
	-- When a thumbnail clears the top of the feed, snap it back to the bottom
	-- and randomize its content — feels like the algorithm never stops feeding.
	local THUMB_HEIGHT = 0.42
	local thumbCount = #thumbs
	task.spawn(function()
		while #thumbs > 0 and thumbs[1].Parent do
			task.wait(0.04)
			for _, thumb in thumbs do
				local pos = thumb.Position
				local newY = pos.Y.Scale - scrollSpeed
				if newY < -THUMB_HEIGHT then
					newY += THUMB_HEIGHT * thumbCount
					randomizeThumbnail(thumb)
				end
				thumb.Position = UDim2.new(pos.X.Scale, pos.X.Offset, newY, pos.Y.Offset)
			end
		end
	end)
end

local function startCorePulse(core: Part, light: PointLight)
	-- Pink → red → purple cycle on the kill core so it reads as DANGER from
	-- across the floor, even before you understand the gravity mechanic.
	local palette = {
		Color3.fromRGB(255, 50, 150),
		Color3.fromRGB(255, 80, 80),
		Color3.fromRGB(180, 60, 220),
		Color3.fromRGB(255, 120, 60),
	}
	task.spawn(function()
		local i = 1
		while core.Parent do
			task.wait(0.5)
			i = (i % #palette) + 1
			core.Color = palette[i]
			if light.Parent then
				light.Color = palette[i]
			end
		end
	end)
end

local function decorateShortsFloor(parent: Folder, floor: Part): (Vector3, number)
	local center = floor.Position
	local pillarCenter = center + Vector3.new(0, SHORTS_BIG_PHONE_SIZE.Y / 2 + 1, 0)

	-- ONE phone-shaped pillar at the dead center, with animated SHORTS feeds
	-- on BOTH faces. The previous two-phone setup put a smaller phone behind
	-- the big phone, but the big phone's dark BACK face occluded the small
	-- phone from one side — you'd see a "weird black rectangle" instead of
	-- the second screen. With screens on both faces of a single phone, the
	-- scrolling feed is visible whichever direction you approach from.
	local phone = Common.newPart({
		Name = "ShortsPhone",
		Size = SHORTS_BIG_PHONE_SIZE,
		CFrame = CFrame.new(pillarCenter),
		Anchored = true,
		Material = Enum.Material.SmoothPlastic,
		Color = Color3.fromRGB(20, 16, 30),
		CanCollide = false,
		Parent = parent,
	}) :: Part

	-- Front (-Z) and Back (+Z) both get a feed. Each runs its own animation
	-- thread so the two sides scroll independently — gives the impression
	-- the algorithm is feeding different content to each side.
	local frontThumbs = buildPhoneScreen(phone, Enum.NormalId.Front)
	startScreenAnimation(frontThumbs, 0.014)
	local backThumbs = buildPhoneScreen(phone, Enum.NormalId.Back)
	startScreenAnimation(backThumbs, 0.012)

	-- KILL CORE — the "blackhole" itself. Sits at the dead center of the
	-- pillar on the floor surface. Glowing, particle-emitting, pulsing.
	local core = Common.newPart({
		ClassName = "Part",
		Name = "ShortsKillCore",
		Size = Vector3.new(2.5, 2.5, 2.5),
		CFrame = CFrame.new(center + Vector3.new(0, 1.5, 0)),
		Anchored = true,
		Material = Enum.Material.Neon,
		Color = Color3.fromRGB(255, 50, 150),
		CanCollide = false,
		Transparency = 0.05,
		Parent = parent,
	}) :: Part
	core.Shape = Enum.PartType.Ball

	local sparkle = Instance.new("ParticleEmitter")
	sparkle.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	sparkle.Color = ColorSequence.new(Color3.fromRGB(255, 100, 220))
	sparkle.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.6),
		NumberSequenceKeypoint.new(1, 0.1),
	})
	sparkle.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(1, 1),
	})
	sparkle.Lifetime = NumberRange.new(0.8, 1.5)
	sparkle.Rate = 60
	sparkle.Speed = NumberRange.new(2, 5)
	sparkle.SpreadAngle = Vector2.new(180, 180)
	sparkle.Acceleration = Vector3.new(0, 6, 0)
	sparkle.LightEmission = 0.6
	sparkle.Parent = core

	local light = Instance.new("PointLight")
	light.Brightness = 6
	light.Range = 22
	light.Color = Color3.fromRGB(255, 60, 180)
	light.Parent = core
	startCorePulse(core, light)

	-- KILL-RADIUS RIM — a glowing pink ring on the floor showing the danger
	-- zone, so the player visually understands "don't go inside this".
	local rim = Common.newPart({
		ClassName = "Part",
		Name = "ShortsKillRim",
		Size = Vector3.new(0.25, SHORTS_KILL_RADIUS * 2 + 1, SHORTS_KILL_RADIUS * 2 + 1),
		CFrame = CFrame.new(center + Vector3.new(0, 1.15, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Anchored = true,
		Material = Enum.Material.Neon,
		Color = Color3.fromRGB(255, 80, 130),
		Transparency = 0.4,
		CanCollide = false,
		Parent = parent,
	})
	rim.Shape = Enum.PartType.Cylinder

	-- "SHORTS / REELS" title banner — big, slanted, on the side of the floor.
	local titleBoard = Common.newPart({
		ClassName = "Part",
		Name = "ShortsTitle",
		Size = Vector3.new(28, 7, 0.5),
		CFrame = CFrame.new(center + Vector3.new(0, 6, FLOOR_RADIUS + 5))
			* CFrame.Angles(0, math.rad(180), 0),
		Anchored = true,
		Material = Enum.Material.Neon,
		Color = Color3.fromRGB(255, 60, 130),
		CanCollide = false,
		Parent = parent,
	})
	Common.newSurfaceLabel(
		titleBoard,
		"SHORTS / REELS",
		Enum.NormalId.Front,
		Color3.fromRGB(255, 255, 255)
	)
	Common.newSurfaceLabel(
		titleBoard,
		"SHORTS / REELS",
		Enum.NormalId.Back,
		Color3.fromRGB(255, 255, 255)
	)

	return Vector3.new(center.X, center.Y, center.Z), SHORTS_KILL_RADIUS
end

local function buildShortsWarningSign(parent: Folder)
	-- Pin a big yellow caution sign to the LANDING pad of the SPAWN→SHORTS
	-- staircase so the player reads it the instant they arrive — facing
	-- inward toward the kill core they need to avoid.
	-- Floor 1's spiral landing sits at angle 30° + 180° = 210° at the
	-- LANDING_RADIUS, height = floor 2's top.
	local angle = math.rad(1 * 30) + math.rad(180)
	local landingY = ORIGIN.Y + FLOOR_HEIGHT + 1 -- floor 2's top surface
	local landingCenter = ORIGIN
		+ Vector3.new(
			math.cos(angle) * LANDING_RADIUS,
			landingY - ORIGIN.Y,
			math.sin(angle) * LANDING_RADIUS
		)

	-- Sign faces inward toward the kill core.
	local lookTarget = Vector3.new(ORIGIN.X, landingCenter.Y, ORIGIN.Z)
	Common.newPart({
		Name = "ShortsSignPost",
		ClassName = "Part",
		Size = Vector3.new(0.6, 6, 0.6),
		CFrame = CFrame.new(landingCenter + Vector3.new(0, 3.5, 0)),
		Anchored = true,
		Material = Enum.Material.Wood,
		Color = Color3.fromRGB(110, 80, 60),
		Parent = parent,
	})
	local board = Common.newPart({
		Name = "ShortsSignBoard",
		ClassName = "Part",
		Size = Vector3.new(13, 5.5, 0.5),
		CFrame = CFrame.new(
			landingCenter + Vector3.new(0, 7.5, 0),
			Vector3.new(lookTarget.X, landingCenter.Y + 7.5, lookTarget.Z)
		),
		Anchored = true,
		Material = Enum.Material.SmoothPlastic,
		Color = Color3.fromRGB(245, 215, 70),
		Parent = parent,
	}) :: Part
	-- Yellow + black "caution stripe" border via a slightly larger backing.
	local backing = Common.newPart({
		Name = "ShortsSignBacking",
		ClassName = "Part",
		Size = Vector3.new(13.6, 6.1, 0.4),
		CFrame = board.CFrame,
		Anchored = true,
		Material = Enum.Material.SmoothPlastic,
		Color = Color3.fromRGB(20, 18, 24),
		CanCollide = false,
		Parent = parent,
	})
	local _ = backing
	Common.newSurfaceLabel(
		board,
		"⚠️  LEVEL 1: SHORTS / REELS  ⚠️\nDON'T GET DRAGGED INTO THE MIDDLE!",
		Enum.NormalId.Front,
		Color3.fromRGB(40, 30, 20)
	)
	Common.newSurfaceLabel(
		board,
		"⚠️  LEVEL 1: SHORTS / REELS  ⚠️\nDON'T GET DRAGGED INTO THE MIDDLE!",
		Enum.NormalId.Back,
		Color3.fromRGB(40, 30, 20)
	)
end

-- Generic helper for the warning signs that sit on every staircase landing
-- pad. Pin one yellow caution board at the entrance to each floor with a
-- combined "real-life lesson + game instruction" message, so the player
-- always knows what they're walking into.
local function buildFloorSign(
	parent: Folder,
	fromFloorIndex: number,
	headline: string,
	instruction: string,
	signName: string
)
	local angle = math.rad(fromFloorIndex * 30) + math.rad(180)
	local landingY = ORIGIN.Y + fromFloorIndex * FLOOR_HEIGHT + 1 -- next floor's top surface
	local landingCenter = ORIGIN
		+ Vector3.new(
			math.cos(angle) * LANDING_RADIUS,
			landingY - ORIGIN.Y,
			math.sin(angle) * LANDING_RADIUS
		)

	-- Sign faces inward toward the floor's center, where the player is heading.
	local lookTarget = Vector3.new(ORIGIN.X, landingCenter.Y, ORIGIN.Z)
	Common.newPart({
		Name = signName .. "_Post",
		ClassName = "Part",
		Size = Vector3.new(0.6, 6, 0.6),
		CFrame = CFrame.new(landingCenter + Vector3.new(0, 3.5, 0)),
		Anchored = true,
		Material = Enum.Material.Wood,
		Color = Color3.fromRGB(110, 80, 60),
		Parent = parent,
	})
	local board = Common.newPart({
		Name = signName .. "_Board",
		ClassName = "Part",
		Size = Vector3.new(14, 6, 0.5),
		CFrame = CFrame.new(
			landingCenter + Vector3.new(0, 7.5, 0),
			Vector3.new(lookTarget.X, landingCenter.Y + 7.5, lookTarget.Z)
		),
		Anchored = true,
		Material = Enum.Material.SmoothPlastic,
		Color = Color3.fromRGB(245, 215, 70),
		Parent = parent,
	}) :: Part
	-- Black "caution stripe" backing slightly larger than the board.
	Common.newPart({
		Name = signName .. "_Backing",
		ClassName = "Part",
		Size = Vector3.new(14.6, 6.6, 0.4),
		CFrame = board.CFrame,
		Anchored = true,
		Material = Enum.Material.SmoothPlastic,
		Color = Color3.fromRGB(20, 18, 24),
		CanCollide = false,
		Parent = parent,
	})

	local message = headline .. "\n" .. instruction
	Common.newSurfaceLabel(board, message, Enum.NormalId.Front, Color3.fromRGB(40, 30, 20))
	Common.newSurfaceLabel(board, message, Enum.NormalId.Back, Color3.fromRGB(40, 30, 20))
end

-- Per-floor copy. Each sign pairs the gameplay instruction with a real-life
-- mirror so the climb has a lesson at every level, not just SHORTS + GRASS.
local function buildAllFloorSigns(parent: Folder)
	-- Floor 2 → 3 entry: COMMENTS (falling-emoji hate hazards).
	buildFloorSign(
		parent,
		2,
		"⚠️  LEVEL 2: COMMENTS  ⚠️",
		"DODGE THE HATE — every L / cringe / 'didn't ask' chips your HP.",
		"CommentsSign"
	)
	-- Floor 3 → 4 entry: NOTIFICATIONS (red banner pop-ups blocking the path).
	buildFloorSign(
		parent,
		3,
		"⚠️  LEVEL 3: NOTIFICATIONS  ⚠️",
		"EACH BANNER STOPS YOU — PRESS [E] TO IGNORE AND KEEP MOVING.",
		"NotificationsSign"
	)
	-- Floor 4 → 5 entry: TOUCH GRASS (the final level).
	buildFloorSign(
		parent,
		4,
		"🌱  LEVEL 4: TOUCH GRASS  🌱",
		"HOLD THE PAD FOR 10 SECONDS — this is what real life feels like.",
		"GrassSign"
	)
end

local function decorateNotificationsFloor(parent: Folder, floor: Part, banners: { Part })
	-- A scattered cluster of permanent red notification banners across the
	-- floor. Each banner is solid + visible from the start — they're
	-- physical obstacles, not pop-ups. The Tower gameplay layer hooks
	-- Touched on each one: walking into a banner stops the player and shows
	-- a "PRESS [E] TO IGNORE" prompt; pressing E dismisses it (transparent +
	-- non-colliding) and lets the player continue. Each banner stores its
	-- label text in an attribute so the prompt can echo what the banner says.
	local center = floor.Position
	local labels = {
		"BREAKING NEWS!",
		"URGENT REPLY",
		"YOU'VE GOT MAIL",
		"TRENDING NOW",
		"DON'T MISS THIS",
		"TAP TO OPEN",
		"NEW FOLLOWER",
		"REPLY GUYS WAITING",
		"5 NEW DMs",
	}
	for i = 1, #labels do
		local angle = math.rad((i - 1) * (360 / #labels) + 15)
		local radius = FLOOR_RADIUS - 7 - ((i % 3) * 2) -- some closer to center, some further
		local heightOffset = 3 + ((i % 2) * 3) -- staggered vertically (3 or 6 studs up)
		local pos = center
			+ Vector3.new(math.cos(angle) * radius, heightOffset, math.sin(angle) * radius)
		local cf = CFrame.new(pos, center + Vector3.new(0, heightOffset, 0))
		local banner = Common.newPart({
			Name = "NotificationBanner_" .. i,
			Size = Vector3.new(14, 4, 0.5),
			CFrame = cf,
			Anchored = true,
			Material = Enum.Material.Neon,
			Color = Color3.fromRGB(230, 60, 60),
			Transparency = 0.05, -- visible from the start
			CanCollide = true, -- solid obstacle until dismissed
			Parent = parent,
		}) :: Part
		banner:SetAttribute("LabelText", labels[i])
		Common.newSurfaceLabel(
			banner,
			"🔔  " .. labels[i],
			Enum.NormalId.Front,
			Color3.fromRGB(255, 255, 255)
		)
		Common.newSurfaceLabel(
			banner,
			"🔔  " .. labels[i],
			Enum.NormalId.Back,
			Color3.fromRGB(255, 255, 255)
		)
		table.insert(banners, banner)
	end
end

local function buildGrassScene(parent: Folder, floor: Part)
	-- Sun rays — four translucent neon prisms slanting in from above the pad.
	local center = floor.Position
	for i = 0, 3 do
		local angle = math.rad(i * 90 + 45)
		local rayBase = center + Vector3.new(math.cos(angle) * 8, 22, math.sin(angle) * 8)
		local rayTip = center + Vector3.new(0, 4, 0)
		local mid = (rayBase + rayTip) / 2
		local cf = CFrame.new(mid, rayTip)
		local ray = Common.makePlatform(
			parent,
			cf,
			Vector3.new(2.5, 2.5, (rayBase - rayTip).Magnitude),
			Color3.fromRGB(255, 240, 160),
			Enum.Material.Neon
		)
		ray.Transparency = 0.55
		ray.CanCollide = false
	end

	-- Four trees at the corners of the grass floor.
	local treeOffsets = {
		Vector3.new(-FLOOR_RADIUS + 4, 0, -FLOOR_RADIUS + 4),
		Vector3.new(FLOOR_RADIUS - 4, 0, -FLOOR_RADIUS + 4),
		Vector3.new(-FLOOR_RADIUS + 4, 0, FLOOR_RADIUS - 4),
		Vector3.new(FLOOR_RADIUS - 4, 0, FLOOR_RADIUS - 4),
	}
	for i, offset in treeOffsets do
		local trunkBase = center + offset + Vector3.new(0, 4, 0)
		local trunk = Common.newPart({
			ClassName = "Part",
			Name = "TreeTrunk_" .. i,
			Size = Vector3.new(2, 6, 2),
			CFrame = CFrame.new(trunkBase),
			Anchored = true,
			Material = Enum.Material.Wood,
			Color = Color3.fromRGB(110, 75, 50),
			Parent = parent,
		})
		trunk.Shape = Enum.PartType.Cylinder
		trunk.Orientation = Vector3.new(0, 0, 90)

		local foliage = Common.newPart({
			ClassName = "Part",
			Name = "TreeFoliage_" .. i,
			Size = Vector3.new(8, 8, 8),
			CFrame = CFrame.new(trunkBase + Vector3.new(0, 4, 0)),
			Anchored = true,
			Material = Enum.Material.Grass,
			Color = Color3.fromRGB(80, 180, 80),
			Parent = parent,
		})
		foliage.Shape = Enum.PartType.Ball

		-- Tiny darker accent cluster so the foliage doesn't read as one flat ball.
		local accent = Common.newPart({
			ClassName = "Part",
			Name = "TreeFoliage_" .. i .. "_accent",
			Size = Vector3.new(5, 5, 5),
			CFrame = CFrame.new(trunkBase + Vector3.new(2, 6, -1)),
			Anchored = true,
			Material = Enum.Material.Grass,
			Color = Color3.fromRGB(60, 150, 60),
			Parent = parent,
		})
		accent.Shape = Enum.PartType.Ball
	end

	-- Bird perched on the tallest accent — a small dark silhouette part.
	local bird = Common.newPart({
		ClassName = "Part",
		Name = "Bird",
		Size = Vector3.new(1.4, 0.9, 0.6),
		CFrame = CFrame.new(center + Vector3.new(FLOOR_RADIUS - 6, 12, FLOOR_RADIUS - 5)),
		Anchored = true,
		Material = Enum.Material.SmoothPlastic,
		Color = Color3.fromRGB(50, 50, 60),
		Parent = parent,
	})
	bird.Shape = Enum.PartType.Ball

	-- "BREATHE" peace banner under the pad.
	local banner = Common.makePlatform(
		parent,
		CFrame.new(center + Vector3.new(0, 0.05, FLOOR_RADIUS - 6)),
		Vector3.new(20, 0.2, 5),
		Color3.fromRGB(255, 250, 220),
		Enum.Material.SmoothPlastic
	)
	Common.newSurfaceLabel(banner, "YOU MADE IT.", Enum.NormalId.Top, Color3.fromRGB(80, 130, 80))
end

local function buildCapturePad(parent: Folder, topFloor: Part): Part
	local center = topFloor.Position + Vector3.new(0, 2, 0)
	local pad = Common.newPart({
		Name = "TouchGrassPad",
		Size = Vector3.new(14, 1, 14),
		CFrame = CFrame.new(center),
		Anchored = true,
		CanCollide = true,
		Material = Enum.Material.Grass,
		Color = Color3.fromRGB(80, 220, 80),
		TopSurface = Enum.SurfaceType.Smooth,
		Parent = parent,
	}) :: Part

	-- Glowing ring underneath.
	Common.newPart({
		Name = "PadGlow",
		ClassName = "Part",
		Size = Vector3.new(20, 0.2, 20),
		CFrame = CFrame.new(center + Vector3.new(0, -0.4, 0)),
		Anchored = true,
		CanCollide = false,
		Material = Enum.Material.Neon,
		Color = Color3.fromRGB(255, 240, 100),
		Transparency = 0.3,
		Parent = parent,
	})

	Common.newBillboard(pad, "TOUCH GRASS\nHOLD TO WIN", UDim2.new(0, 360, 0, 100), 6)

	return pad
end

local function buildFallCatcher(parent: Folder): Part
	-- Catches knocked-off players. Touching it teleports them back to spawn.
	local catcher = Common.newPart({
		Name = "FallCatcher",
		Size = Vector3.new(400, 4, 400),
		CFrame = CFrame.new(ORIGIN + Vector3.new(0, -50, 0)),
		Anchored = true,
		CanCollide = false,
		Material = Enum.Material.Neon,
		Color = Color3.fromRGB(255, 80, 80),
		Transparency = 0.6,
		Parent = parent,
	}) :: Part
	return catcher
end

function Tower.build(workspaceFolder: Folder): TowerRefs
	local root = Instance.new("Folder")
	root.Name = "TowerMap"
	root.Parent = workspaceFolder

	local floors: { Part } = {}
	local notificationBanners: { Part } = {}
	local shortsCenter: Vector3 = Vector3.zero
	local shortsKillRadius: number = SHORTS_KILL_RADIUS
	for i = 1, #FLOORS do
		local floor = buildFloor(root, i)
		table.insert(floors, floor)
		local data = FLOORS[i]
		if data.name == "SHORTS" then
			shortsCenter, shortsKillRadius = decorateShortsFloor(root, floor)
		elseif data.name == "NOTIFICATIONS" then
			decorateNotificationsFloor(root, floor, notificationBanners)
		elseif data.name == "GRASS" then
			buildGrassScene(root, floor)
		end
	end

	buildShortsWarningSign(root)
	buildAllFloorSigns(root)

	local capturePad = buildCapturePad(root, floors[#floors])
	local fallCatcher = buildFallCatcher(root)

	-- Hazard spawn cframes (above each "hazard" floor — drop falling hazards from above).
	local hazardZones = {}
	for i, data in FLOORS do
		if data.hazards then
			local height = (i - 1) * FLOOR_HEIGHT
			table.insert(hazardZones, CFrame.new(ORIGIN + Vector3.new(0, height + 18, 0)))
		end
	end

	-- Spawn point: center of bottom floor, slightly raised.
	local spawnCFrame = CFrame.new(ORIGIN + Vector3.new(0, 4, 0))

	return {
		root = root,
		spawnCFrame = spawnCFrame,
		capturePad = capturePad,
		floors = floors,
		hazardZones = hazardZones,
		fallCatcher = fallCatcher,
		notificationBanners = notificationBanners,
		shortsCenter = shortsCenter,
		shortsKillRadius = shortsKillRadius,
	}
end

return Tower
