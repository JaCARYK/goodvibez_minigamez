--!strict
-- The Feed map builder. Open arena divided into a grid of paintable tiles.
-- Decorative giant "post" walls + cover platforms + two team spawn corners.
-- Returns refs the Feed service uses to track tile ownership.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local Common = require(script.Parent:WaitForChild("Common"))

local Feed = {}

local ORIGIN = Maps.ZONE_ORIGINS[Maps.FEED]
local GRID_SIZE = 12 -- tiles per side
local TILE_SIZE = 16 -- studs per tile
local ARENA_SIZE = GRID_SIZE * TILE_SIZE -- 192 studs
local NEUTRAL_COLOR = Color3.fromRGB(245, 240, 230)

export type FeedRefs = {
	root: Folder,
	tiles: { Part }, -- flat list of all tiles, indexable
	gridSize: number,
	tileSize: number,
	arenaSize: number,
	truthSpawnCFrame: CFrame,
	hypeSpawnCFrame: CFrame,
	spawnCFrame: CFrame, -- pre-match spawn (centered)
	covers: { Part },
	gridOrigin: Vector3,
}

local SAMPLE_POSTS = {
	"verified scientists confirm... 🌶️",
	"so apparently the mayor is a lizard",
	"BREAKING: gravity may not be real",
	"if you eat 7 apples a day you can fly",
	"ai chefs have decided pizza is a salad",
	"fact-check: birds are real (it's true)",
	"my cousin's dentist saw the truth",
	"new study: study itself is misinformation",
}

local WALL_HEIGHT = 3
local ENTRY_GAP_WIDTH = 24
local TRUTH_WALL_COLOR = Color3.fromRGB(80, 200, 255)
local HYPE_WALL_COLOR = Color3.fromRGB(255, 90, 200)

local function buildFloor(parent: Folder, gridOrigin: Vector3, tiles: { Part })
	-- Border wall — short enough to read as a boundary but easy to step over.
	-- North + south runs are continuous; east + west (team sides) are split
	-- with a center gap so each spawn can walk straight in. Each team-side
	-- wall is tinted that team's color so the entry reads at a glance.
	local borderColor = Color3.fromRGB(60, 50, 80)
	for _, side in { -1, 1 } do
		Common.makePlatform(
			parent,
			CFrame.new(ORIGIN + Vector3.new(0, WALL_HEIGHT / 2, side * (ARENA_SIZE / 2 + 1))),
			Vector3.new(ARENA_SIZE, WALL_HEIGHT, 2),
			borderColor,
			Enum.Material.Neon
		)
	end
	local segLen = (ARENA_SIZE - ENTRY_GAP_WIDTH) / 2
	local segCenterOffset = ENTRY_GAP_WIDTH / 2 + segLen / 2
	for _, side in { -1, 1 } do
		local color = (side == -1) and TRUTH_WALL_COLOR or HYPE_WALL_COLOR
		for _, zSign in { -1, 1 } do
			Common.makePlatform(
				parent,
				CFrame.new(
					ORIGIN
						+ Vector3.new(
							side * (ARENA_SIZE / 2 + 1),
							WALL_HEIGHT / 2,
							zSign * segCenterOffset
						)
				),
				Vector3.new(2, WALL_HEIGHT, segLen),
				color,
				Enum.Material.Neon
			)
		end
	end

	-- Tile grid. Each tile carries a hidden SurfaceGui label on its top face;
	-- the Feed service flips it on with a misinformation blurb when HYPE
	-- paints the tile, and briefly with a "TRUTH REESTABLISHED"-style flash
	-- when TRUTH overwrites a HYPE tile. Hidden by default so neutral floors
	-- read as a clean grid.
	for r = 1, GRID_SIZE do
		for c = 1, GRID_SIZE do
			local cx = gridOrigin.X + (c - 1) * TILE_SIZE + TILE_SIZE / 2
			local cz = gridOrigin.Z + (r - 1) * TILE_SIZE + TILE_SIZE / 2
			local tile = Common.newPart({
				Name = string.format("Tile_%d_%d", r, c),
				Size = Vector3.new(TILE_SIZE - 0.4, 1, TILE_SIZE - 0.4),
				CFrame = CFrame.new(cx, ORIGIN.Y, cz),
				Anchored = true,
				CanCollide = true,
				Material = Enum.Material.SmoothPlastic,
				Color = NEUTRAL_COLOR,
				TopSurface = Enum.SurfaceType.Smooth,
				Parent = parent,
			}) :: Part
			tile:SetAttribute("Paintable", true)
			tile:SetAttribute("Team", "Neutral")
			tile:SetAttribute("LastPaintedAt", 0)

			local sg = Instance.new("SurfaceGui")
			sg.Name = "TileLabel"
			sg.Adornee = tile
			sg.Face = Enum.NormalId.Top
			sg.LightInfluence = 0
			sg.PixelsPerStud = 50
			sg.AlwaysOnTop = false
			sg.Enabled = false
			sg.Parent = tile

			local lbl = Instance.new("TextLabel")
			lbl.Name = "Text"
			lbl.AnchorPoint = Vector2.new(0.5, 0.5)
			lbl.Position = UDim2.fromScale(0.5, 0.5)
			lbl.Size = UDim2.fromScale(0.92, 0.92)
			lbl.BackgroundTransparency = 1
			lbl.Text = ""
			lbl.TextColor3 = Color3.fromRGB(40, 30, 0)
			lbl.TextScaled = true
			lbl.TextWrapped = true
			lbl.Font = Enum.Font.LuckiestGuy
			lbl.TextStrokeTransparency = 0.4
			lbl.TextStrokeColor3 = Color3.fromRGB(255, 255, 255)
			lbl.Parent = sg

			table.insert(tiles, tile)
		end
	end
end

local function buildCovers(parent: Folder, covers: { Part })
	-- A handful of rectangular cover platforms players can use for blocking shots.
	-- They aren't paintable — keep the floor calculation pure.
	local positions = {
		Vector3.new(-30, 3, -30),
		Vector3.new(30, 3, -30),
		Vector3.new(-30, 3, 30),
		Vector3.new(30, 3, 30),
		Vector3.new(0, 3, 0),
	}
	for _, p in positions do
		local cover = Common.makePlatform(
			parent,
			CFrame.new(ORIGIN + p),
			Vector3.new(10, 6, 4),
			Color3.fromRGB(60, 50, 80),
			Enum.Material.Slate
		) :: Part
		table.insert(covers, cover)
	end
end

local function buildPostWalls(parent: Folder)
	-- Big floating tweet-shaped panels around the perimeter.
	for i = 1, 6 do
		local angle = math.rad(i * 60)
		local r = ARENA_SIZE / 2 - 10
		local pos = ORIGIN + Vector3.new(math.cos(angle) * r, 18, math.sin(angle) * r)
		local wall = Common.makePlatform(
			parent,
			CFrame.new(pos) * CFrame.Angles(0, angle, 0),
			Vector3.new(20, 10, 1),
			Color3.fromRGB(255, 255, 255),
			Enum.Material.SmoothPlastic
		)
		Common.newSurfaceLabel(
			wall,
			SAMPLE_POSTS[((i - 1) % #SAMPLE_POSTS) + 1],
			Enum.NormalId.Front,
			Color3.fromRGB(40, 20, 60)
		)
	end
end

local function buildTeamSpawn(parent: Folder, basePos: Vector3, color: Color3, label: string)
	-- Plaza top sits flush with tile top (both at y=0.5) so walking from spawn
	-- onto the arena is a clean continuous surface — no step, no jump needed.
	local plaza = Common.makePlatform(
		parent,
		CFrame.new(basePos + Vector3.new(0, 0, 0)),
		Vector3.new(20, 1, 20),
		color,
		Enum.Material.Neon
	)
	Common.newBillboard(plaza, label, UDim2.new(0, 240, 0, 70), 8)
end

function Feed.build(workspaceFolder: Folder): FeedRefs
	local root = Instance.new("Folder")
	root.Name = "FeedMap"
	root.Parent = workspaceFolder

	-- Grid origin = top-left corner of the floor in world space.
	local gridOrigin = ORIGIN - Vector3.new(ARENA_SIZE / 2, 0, ARENA_SIZE / 2)
	local tiles: { Part } = {}
	buildFloor(root, gridOrigin, tiles)

	local covers: { Part } = {}
	buildCovers(root, covers)
	buildPostWalls(root)

	-- Team spawns butt up against the wall gap so the plaza right edge meets
	-- the arena's first tile with no void between them.
	local truthPos = ORIGIN + Vector3.new(-ARENA_SIZE * 0.5 - 10, 0, 0)
	local hypePos = ORIGIN + Vector3.new(ARENA_SIZE * 0.5 + 10, 0, 0)
	buildTeamSpawn(root, truthPos, Color3.fromRGB(80, 200, 255), "TRUTH SPAWN")
	buildTeamSpawn(root, hypePos, Color3.fromRGB(255, 90, 200), "HYPE SPAWN")

	return {
		root = root,
		tiles = tiles,
		gridSize = GRID_SIZE,
		tileSize = TILE_SIZE,
		arenaSize = ARENA_SIZE,
		truthSpawnCFrame = CFrame.new(truthPos + Vector3.new(0, 6, 0)),
		hypeSpawnCFrame = CFrame.new(hypePos + Vector3.new(0, 6, 0)),
		spawnCFrame = CFrame.new(ORIGIN + Vector3.new(0, 30, 0)), -- pre-match overhead view
		covers = covers,
		gridOrigin = gridOrigin,
	}
end

return Feed
