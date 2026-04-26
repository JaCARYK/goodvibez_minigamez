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
	roadTopY: number, -- world-Y of the asphalt surface (FRIEND walks here)
	sidewalkTopY: number, -- world-Y of the sidewalk surface (bullies spawn here)
	bystanderSpawns: { Vector3 }, -- foot positions for friendly civilians lining the route
	finishCheerSpots: { Vector3 }, -- foot positions for cheering crowd at the finish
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
			CFrame.new(
				ORIGIN
					+ Vector3.new(
						TRACK_LENGTH * 0.5,
						0,
						side * (TRACK_WIDTH * 0.5 + SIDEWALK_WIDTH * 0.5)
					)
			),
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

local function buildBuilding(
	parent: Folder,
	basePos: Vector3,
	width: number,
	depth: number,
	color: Color3
)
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
			local windowPos = basePos
				+ Vector3.new(col * (width * 0.3), floor * 5 + 2, depth * 0.5 + 0.05)
			Common.makePlatform(
				parent,
				CFrame.new(windowPos),
				Vector3.new(2.5, 2.5, 0.2),
				Color3.fromRGB(120, 200, 255),
				Enum.Material.Neon
			).Transparency =
				0.3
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
				).Transparency =
					0.4
			end
		end

		-- Lamppost on each sidewalk every other segment.
		if math.fmod(math.floor(x / ALLEY_SPACING), 1) == 0 then
			for _, side in { 1, -1 } do
				buildLamppost(
					parent,
					ORIGIN + Vector3.new(x + segmentWidth * 0.5, 0, side * (TRACK_WIDTH * 0.5 + 2))
				)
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
	Common.newSurfaceLabel(
		signPart,
		"PROTECT\nTHE FRIEND",
		Enum.NormalId.Front,
		Color3.fromRGB(20, 20, 30)
	)
	Common.newSurfaceLabel(
		signPart,
		"PROTECT\nTHE FRIEND",
		Enum.NormalId.Back,
		Color3.fromRGB(20, 20, 30)
	)
end

local function buildFinish(parent: Folder): Part
	-- FRIEND's home at the end of the track. A small wood + slate cottage with
	-- an open doorway facing the approach. The floor doubles as the gameplay
	-- "finishPart" so the rest of the system (waypoints, cheer crowd, finish
	-- check) keeps working without touching downstream code.
	local finishPos = ORIGIN + Vector3.new(TRACK_LENGTH + 30, -1, 0)

	-- Front yard (still grass — the house sits on a lawn, not a void).
	Common.makePlatform(
		parent,
		CFrame.new(finishPos),
		Vector3.new(60, 1, TRACK_WIDTH + SIDEWALK_WIDTH * 2),
		Color3.fromRGB(80, 220, 80),
		Enum.Material.Grass
	)

	-- Stone walkway from the approach lane to the doorway.
	Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(-12, 0.06, 0)),
		Vector3.new(16, 0.2, 4),
		Color3.fromRGB(180, 170, 150),
		Enum.Material.Slate
	)

	-- Floor pad — same size + height as the old grass pad so cheer-crowd math
	-- and FRIEND's last waypoint don't shift. Restyled as wood planks.
	local pad = Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(0, 0.5, 0)),
		Vector3.new(20, 1, 16),
		Color3.fromRGB(168, 132, 92),
		Enum.Material.WoodPlanks
	) :: Part
	pad.Name = "FinishPad"

	-- Walls. Origin sits at finishPos; floor center +0.5 in Y.
	local wallColor = Color3.fromRGB(220, 195, 160) -- warm cream siding
	local wallTopY = finishPos.Y + 1 + 5 -- floor top + half wall height
	local wallSizeY = 10

	-- Back wall (+X side, opposite the approach).
	Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(9.75, wallTopY - finishPos.Y, 0)),
		Vector3.new(0.5, wallSizeY, 16),
		wallColor,
		Enum.Material.WoodPlanks
	)
	-- Side walls.
	Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(0, wallTopY - finishPos.Y, -7.75)),
		Vector3.new(20, wallSizeY, 0.5),
		wallColor,
		Enum.Material.WoodPlanks
	)
	Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(0, wallTopY - finishPos.Y, 7.75)),
		Vector3.new(20, wallSizeY, 0.5),
		wallColor,
		Enum.Material.WoodPlanks
	)
	-- Front wall — split around a 6-wide × 7-tall doorway centered on Z=0.
	Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(-9.75, wallTopY - finishPos.Y, -5.5)),
		Vector3.new(0.5, wallSizeY, 5),
		wallColor,
		Enum.Material.WoodPlanks
	)
	Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(-9.75, wallTopY - finishPos.Y, 5.5)),
		Vector3.new(0.5, wallSizeY, 5),
		wallColor,
		Enum.Material.WoodPlanks
	)
	-- Lintel above doorway.
	Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(-9.75, finishPos.Y + 9 - finishPos.Y, 0)),
		Vector3.new(0.5, 3, 6),
		wallColor,
		Enum.Material.WoodPlanks
	)

	-- Roof — flat slate slab with eaves overhanging the walls a bit.
	Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(0, wallTopY - finishPos.Y + 5.25, 0)),
		Vector3.new(24, 0.5, 20),
		Color3.fromRGB(70, 75, 90),
		Enum.Material.Slate
	)
	-- Roof rim (small frieze under the eaves) for visual depth.
	Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(0, wallTopY - finishPos.Y + 4.85, 0)),
		Vector3.new(22, 0.4, 18),
		Color3.fromRGB(140, 110, 80),
		Enum.Material.Wood
	)

	-- Front porch step + welcome mat.
	Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(-10, 0.5, 0)),
		Vector3.new(0.6, 0.5, 8),
		Color3.fromRGB(110, 90, 70),
		Enum.Material.Wood
	)
	Common.makePlatform(
		parent,
		CFrame.new(finishPos + Vector3.new(-10.5, 0.78, 0)),
		Vector3.new(0.1, 0.05, 4.5),
		Color3.fromRGB(195, 60, 60),
		Enum.Material.Fabric
	)

	-- Side windows — small bright squares on the side walls.
	for _, sideZ in { -7.55, 7.55 } do
		Common.makePlatform(
			parent,
			CFrame.new(finishPos + Vector3.new(-3, wallTopY - finishPos.Y + 1, sideZ)),
			Vector3.new(3, 3, 0.2),
			Color3.fromRGB(255, 235, 180),
			Enum.Material.SmoothPlastic
		)
		Common.makePlatform(
			parent,
			CFrame.new(finishPos + Vector3.new(4, wallTopY - finishPos.Y + 1, sideZ)),
			Vector3.new(3, 3, 0.2),
			Color3.fromRGB(255, 235, 180),
			Enum.Material.SmoothPlastic
		)
	end

	-- "FRIEND'S HOME" sign above the doorway.
	Common.newBillboard(pad, "FRIEND'S HOME", UDim2.new(0, 320, 0, 100), 11)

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

	local sidewalkTopY = ORIGIN.Y + 0.5

	-- Bystander spawn slots: 7 evenly spaced along the route on alternating
	-- sidewalks. Distinct from bully ambush waypoints — civilians watch from
	-- back porches and recessed doorways, not the curb edge.
	local bystanderSpawns: { Vector3 } = {}
	local bystanderFractions = { 0.08, 0.22, 0.36, 0.5, 0.64, 0.76, 0.88 }
	for i, frac in bystanderFractions do
		local x = ORIGIN.X + frac * TRACK_LENGTH
		local z = ORIGIN.Z + ((i % 2 == 0) and 22 or -22)
		table.insert(bystanderSpawns, Vector3.new(x, sidewalkTopY, z))
	end

	-- Cheering crowd at the finish — half-moon of celebrants on the FAR (+X)
	-- side of the pad, leaving the approach lane (-X) clear so FRIEND has a
	-- straight runway into the grass.
	local finishCheerSpots: { Vector3 } = {}
	local finishY = finishPart.Position.Y + finishPart.Size.Y / 2
	local finishCenter = finishPart.Position
	for i = 1, 14 do
		-- Sweep from -100° to +100° (around +X axis = behind the pad).
		local angle = math.rad(-100 + (i - 1) * (200 / 13))
		local r = 22 + (i % 3) * 2
		local pos = Vector3.new(
			finishCenter.X + math.cos(angle) * r,
			finishY,
			finishCenter.Z + math.sin(angle) * r
		)
		table.insert(finishCheerSpots, pos)
	end

	return {
		root = root,
		spawnCFrame = spawnCFrame,
		startCFrame = startCFrame,
		finishCFrame = finishCFrame,
		finishPart = finishPart,
		waypoints = waypoints,
		zombieSpawns = zombieSpawns,
		answerPadAnchor = answerPadAnchor,
		-- Road centered at ORIGIN.Y - 1 with size.Y = 1 → top at ORIGIN.Y - 0.5.
		-- Sidewalks centered at ORIGIN.Y + 0 with size.Y = 1 → top at ORIGIN.Y + 0.5.
		roadTopY = ORIGIN.Y - 0.5,
		sidewalkTopY = sidewalkTopY,
		bystanderSpawns = bystanderSpawns,
		finishCheerSpots = finishCheerSpots,
	}
end

return BlockParty
