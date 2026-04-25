--!strict
-- Block Party map builder. A 500-stud city street with sidewalks, buildings,
-- alleys (zombie spawn slots), a start plaza, and a grass finish line.
-- Returns refs the BlockParty service uses to spawn FRIEND and zombies.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local Common = require(script.Parent:WaitForChild("Common"))

local BlockParty = {}

local ORIGIN = Maps.ZONE_ORIGINS[Maps.BLOCK_PARTY]
local TRACK_LENGTH = 500
local TRACK_WIDTH = 32
local SIDEWALK_WIDTH = 8
local BUILDING_HEIGHT = 28
local ALLEY_SPACING = 60

export type BlockPartyRefs = {
	root: Folder,
	spawnCFrame: CFrame,
	startCFrame: CFrame,
	finishCFrame: CFrame,
	finishPart: Part,
	waypoints: { Vector3 }, -- world positions FRIEND walks through
	zombieSpawns: { CFrame },
	answerPadAnchor: Part, -- a marker the service uses to position pads near FRIEND
}

local function buildSurface(parent: Folder)
	-- Asphalt road.
	Common.makePlatform(
		parent,
		CFrame.new(ORIGIN + Vector3.new(TRACK_LENGTH * 0.5, -1, 0)),
		Vector3.new(TRACK_LENGTH, 1, TRACK_WIDTH),
		Color3.fromRGB(40, 40, 50),
		Enum.Material.Concrete
	)
	-- Yellow lane stripes.
	for stripe = 0, math.floor(TRACK_LENGTH / 12) do
		Common.makePlatform(
			parent,
			CFrame.new(ORIGIN + Vector3.new(stripe * 12 + 6, -0.4, 0)),
			Vector3.new(6, 0.2, 0.6),
			Color3.fromRGB(255, 220, 80),
			Enum.Material.Neon
		)
	end
	-- Sidewalks.
	for _, side in { 1, -1 } do
		Common.makePlatform(
			parent,
			CFrame.new(ORIGIN + Vector3.new(TRACK_LENGTH * 0.5, 0, side * (TRACK_WIDTH * 0.5 + SIDEWALK_WIDTH * 0.5))),
			Vector3.new(TRACK_LENGTH, 1, SIDEWALK_WIDTH),
			Color3.fromRGB(180, 175, 165),
			Enum.Material.SmoothPlastic
		)
	end
end

local function buildLamppost(parent: Folder, basePos: Vector3)
	Common.makePlatform(
		parent,
		CFrame.new(basePos + Vector3.new(0, 6, 0)),
		Vector3.new(0.6, 12, 0.6),
		Color3.fromRGB(60, 50, 70),
		Enum.Material.Slate
	)
	local lamp = Common.makePlatform(
		parent,
		CFrame.new(basePos + Vector3.new(0, 12, 0)),
		Vector3.new(2, 1.5, 2),
		Color3.fromRGB(255, 220, 130),
		Enum.Material.Neon
	)
	local pl = Instance.new("PointLight")
	pl.Brightness = 1.5
	pl.Range = 18
	pl.Color = Color3.fromRGB(255, 220, 130)
	pl.Parent = lamp
end

local function buildBuilding(parent: Folder, basePos: Vector3, width: number, depth: number, color: Color3)
	local building = Common.makePlatform(
		parent,
		CFrame.new(basePos + Vector3.new(0, BUILDING_HEIGHT * 0.5, 0)),
		Vector3.new(width, BUILDING_HEIGHT, depth),
		color,
		Enum.Material.Brick
	)
	-- Windows.
	for floor = 1, 4 do
		for col = -1, 1 do
			local windowPos = basePos + Vector3.new(col * (width * 0.3), floor * 5 + 2, depth * 0.5 + 0.05)
			Common.makePlatform(
				parent,
				CFrame.new(windowPos),
				Vector3.new(2.5, 2.5, 0.2),
				Color3.fromRGB(120, 200, 255),
				Enum.Material.Neon
			).Transparency = 0.3
		end
	end
end

local function buildBuildingsAndAlleys(parent: Folder, zombieSpawns: { CFrame })
	local sidewalkOuterEdge = TRACK_WIDTH * 0.5 + SIDEWALK_WIDTH
	local buildingDepth = 30
	local buildingZ_pos = sidewalkOuterEdge + buildingDepth * 0.5

	-- Walk along the track placing alternating building/alley pattern on both sides.
	local x = 0
	while x < TRACK_LENGTH do
		local segmentWidth = math.min(ALLEY_SPACING - 6, TRACK_LENGTH - x)
		if segmentWidth < 8 then
			break
		end

		-- Building color varies for visual interest.
		local hue = (x / TRACK_LENGTH) * 0.5 + 0.6
		local color = Color3.fromHSV(hue, 0.4, 0.7)

		for _, side in { 1, -1 } do
			local centerPos = ORIGIN + Vector3.new(x + segmentWidth * 0.5, 0, side * buildingZ_pos)
			buildBuilding(parent, centerPos, segmentWidth, buildingDepth, color)
		end

		-- Alley gap (zombie spawn) after the building, on both sides.
		local alleyX = x + segmentWidth + 3
		if alleyX < TRACK_LENGTH then
			for _, side in { 1, -1 } do
				local alleyPos = ORIGIN + Vector3.new(alleyX, 1, side * (sidewalkOuterEdge + 4))
				table.insert(zombieSpawns, CFrame.new(alleyPos))
				-- Visual marker — a slight floor highlight so players see the spawn point.
				Common.makePlatform(
					parent,
					CFrame.new(alleyPos + Vector3.new(0, -0.4, 0)),
					Vector3.new(6, 0.2, 6),
					Color3.fromRGB(80, 30, 40),
					Enum.Material.Neon
				).Transparency = 0.4
			end
		end

		-- Lamppost on each sidewalk every other segment.
		if math.fmod(math.floor(x / ALLEY_SPACING), 1) == 0 then
			for _, side in { 1, -1 } do
				buildLamppost(parent, ORIGIN + Vector3.new(x + segmentWidth * 0.5, 0, side * (TRACK_WIDTH * 0.5 + 2)))
			end
		end

		x = x + ALLEY_SPACING
	end
end

local function buildStartPlaza(parent: Folder)
	-- Pink-ish start zone with a "BEGIN" sign.
	local plaza = Common.makePlatform(
		parent,
		CFrame.new(ORIGIN + Vector3.new(-30, -1, 0)),
		Vector3.new(60, 1, TRACK_WIDTH + SIDEWALK_WIDTH * 2),
		Color3.fromRGB(180, 100, 160),
		Enum.Material.Neon
	)
	plaza.Transparency = 0.1

	local signPart = Common.makePlatform(
		parent,
		CFrame.new(ORIGIN + Vector3.new(-50, 6, 0)),
		Vector3.new(2, 12, 16),
		Color3.fromRGB(255, 130, 200),
		Enum.Material.Neon
	)
	Common.newSurfaceLabel(signPart, "PROTECT\nTHE FRIEND", Enum.NormalId.Front, Color3.fromRGB(20, 20, 30))
	Common.newSurfaceLabel(signPart, "PROTECT\nTHE FRIEND", Enum.NormalId.Back, Color3.fromRGB(20, 20, 30))
end

local function buildFinish(parent: Folder): Part
	-- Grass finish line at the end of the track.
	local finishPos = ORIGIN + Vector3.new(TRACK_LENGTH + 30, -1, 0)
	Common.makePlatform(
		parent,
		CFrame.new(finishPos),
		Vector3.new(60, 1, TRACK_WIDTH + SIDEWALK_WIDTH * 2),
		Color3.fromRGB(80, 220, 80),
		Enum.Material.Grass
	)
	local pad = Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(0, 0.5, 0)),
		Vector3.new(20, 1, 20),
		Color3.fromRGB(120, 240, 120),
		Enum.Material.Neon
	) :: Part
	pad.Name = "FinishPad"

	Common.newBillboard(pad, "FINISH\nLINE", UDim2.new(0, 320, 0, 100), 8)
	return pad
end

local function buildAnswerPadAnchor(parent: Folder): Part
	-- Invisible marker FRIEND service positions during prompt events.
	local anchor = Common.newPart({
		Name = "AnswerPadAnchor",
		Size = Vector3.new(1, 1, 1),
		CFrame = CFrame.new(ORIGIN + Vector3.new(0, -10, 0)),
		Anchored = true,
		CanCollide = false,
		Transparency = 1,
		Parent = parent,
	}) :: Part
	return anchor
end

function BlockParty.build(workspaceFolder: Folder): BlockPartyRefs
	local root = Instance.new("Folder")
	root.Name = "BlockPartyMap"
	root.Parent = workspaceFolder

	buildSurface(root)
	local zombieSpawns: { CFrame } = {}
	buildBuildingsAndAlleys(root, zombieSpawns)
	buildStartPlaza(root)
	local finishPart = buildFinish(root)

	-- FRIEND walks through these waypoints, evenly spaced along track centerline.
	local waypoints: { Vector3 } = {}
	local steps = 12
	for i = 0, steps do
		local t = i / steps
		table.insert(waypoints, ORIGIN + Vector3.new(t * TRACK_LENGTH, 1, 0))
	end
	-- Add the final approach into the finish pad.
	table.insert(waypoints, finishPart.Position + Vector3.new(0, 1, 0))

	-- Player spawn: in the start plaza behind the FRIEND.
	local spawnCFrame = CFrame.new(ORIGIN + Vector3.new(-25, 4, 0))
	local startCFrame = CFrame.new(ORIGIN + Vector3.new(-10, 4, 0))
	local finishCFrame = CFrame.new(finishPart.Position + Vector3.new(0, 4, 0))

	local answerPadAnchor = buildAnswerPadAnchor(root)

	return {
		root = root,
		spawnCFrame = spawnCFrame,
		startCFrame = startCFrame,
		finishCFrame = finishCFrame,
		finishPart = finishPart,
		waypoints = waypoints,
		zombieSpawns = zombieSpawns,
		answerPadAnchor = answerPadAnchor,
	}
end

return BlockParty
