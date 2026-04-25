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
	hazardZones: { CFrame }, -- spawn cframes for falling-comment-rock hazards
	fallCatcher: Part, -- big plate below the tower; touching it teleports back to spawn
}

local FLOOR_HEIGHT = 40
local FLOOR_RADIUS = 22

-- Theme metadata for each floor. Bottom up.
local FLOORS = {
	{ name = "SPAWN", color = Color3.fromRGB(60, 50, 90), material = Enum.Material.SmoothPlastic, hazards = false },
	{ name = "TIKTOK", color = Color3.fromRGB(255, 80, 130), material = Enum.Material.Neon, hazards = false },
	{ name = "COMMENTS", color = Color3.fromRGB(80, 90, 110), material = Enum.Material.Slate, hazards = true },
	{
		name = "NOTIFICATIONS",
		color = Color3.fromRGB(230, 60, 60),
		material = Enum.Material.Neon,
		hazards = true,
	},
	{ name = "REELS", color = Color3.fromRGB(120, 80, 220), material = Enum.Material.Neon, hazards = false },
	{ name = "GRASS", color = Color3.fromRGB(100, 220, 90), material = Enum.Material.Grass, hazards = false },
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

	-- Surrounding parkour platforms leading up to the next floor.
	if index < #FLOORS then
		local nextHeight = index * FLOOR_HEIGHT
		local rise = nextHeight - height
		local steps = 4
		for s = 1, steps do
			local t = s / (steps + 1)
			local angle = math.rad((s * 95) + (index * 30))
			local offsetR = FLOOR_RADIUS - 3
			local stepCenter = ORIGIN
				+ Vector3.new(math.cos(angle) * offsetR, height + 2 + rise * t, math.sin(angle) * offsetR)
			local stepColor = data.color:Lerp(Color3.fromRGB(255, 255, 255), 0.4)
			Common.makePlatform(
				parent,
				CFrame.new(stepCenter),
				Vector3.new(8, 1, 8),
				stepColor,
				Enum.Material.SmoothPlastic
			)
		end
	end

	return floor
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
	for i = 1, #FLOORS do
		table.insert(floors, buildFloor(root, i))
	end

	local capturePad = buildCapturePad(root, floors[#floors])
	local fallCatcher = buildFallCatcher(root)

	-- Hazard spawn cframes (above each "hazard" floor — drop comment rocks from above).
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
	}
end

return Tower
