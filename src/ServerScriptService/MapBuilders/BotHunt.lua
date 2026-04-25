--!strict
-- Bot Hunt map builder. A 60x60 hangout room: floor, 4 walls, couches, a TV
-- showing fake feed posts, a kitchen counter with bottles, a few standing
-- lamps. No combat needed — this map is about hanging out + observing.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local Common = require(script.Parent:WaitForChild("Common"))

local BotHunt = {}

local ORIGIN = Maps.ZONE_ORIGINS[Maps.BOT_HUNT]
local ROOM_SIZE = 60
local WALL_HEIGHT = 24

export type BotHuntRefs = {
	root: Folder,
	spawnCFrame: CFrame,
	tvScreen: Part,
}

local function buildFloor(parent: Folder)
	-- Carpet floor.
	Common.makePlatform(
		parent,
		CFrame.new(ORIGIN + Vector3.new(0, -1, 0)),
		Vector3.new(ROOM_SIZE, 1, ROOM_SIZE),
		Color3.fromRGB(140, 70, 90),
		Enum.Material.Fabric
	)
end

local function buildWalls(parent: Folder)
	local wallColor = Color3.fromRGB(220, 200, 180)
	-- North wall
	Common.makePlatform(
		parent,
		CFrame.new(ORIGIN + Vector3.new(0, WALL_HEIGHT / 2, ROOM_SIZE / 2)),
		Vector3.new(ROOM_SIZE, WALL_HEIGHT, 1),
		wallColor,
		Enum.Material.SmoothPlastic
	)
	-- South wall
	Common.makePlatform(
		parent,
		CFrame.new(ORIGIN + Vector3.new(0, WALL_HEIGHT / 2, -ROOM_SIZE / 2)),
		Vector3.new(ROOM_SIZE, WALL_HEIGHT, 1),
		wallColor,
		Enum.Material.SmoothPlastic
	)
	-- East
	Common.makePlatform(
		parent,
		CFrame.new(ORIGIN + Vector3.new(ROOM_SIZE / 2, WALL_HEIGHT / 2, 0)),
		Vector3.new(1, WALL_HEIGHT, ROOM_SIZE),
		wallColor,
		Enum.Material.SmoothPlastic
	)
	-- West
	Common.makePlatform(
		parent,
		CFrame.new(ORIGIN + Vector3.new(-ROOM_SIZE / 2, WALL_HEIGHT / 2, 0)),
		Vector3.new(1, WALL_HEIGHT, ROOM_SIZE),
		wallColor,
		Enum.Material.SmoothPlastic
	)
	-- Ceiling — slightly translucent so the room feels open from above.
	local ceiling = Common.makePlatform(
		parent,
		CFrame.new(ORIGIN + Vector3.new(0, WALL_HEIGHT, 0)),
		Vector3.new(ROOM_SIZE, 0.5, ROOM_SIZE),
		Color3.fromRGB(40, 30, 60),
		Enum.Material.SmoothPlastic
	)
	ceiling.Transparency = 0.3
end

local function buildCouch(parent: Folder, basePos: Vector3, rotationY: number)
	local rot = CFrame.Angles(0, rotationY, 0)
	-- Base.
	local base = Common.makePlatform(
		parent,
		CFrame.new(basePos + Vector3.new(0, 1.5, 0)) * rot,
		Vector3.new(12, 2, 4),
		Color3.fromRGB(80, 60, 100),
		Enum.Material.Fabric
	)
	-- Backrest.
	Common.makePlatform(
		parent,
		(CFrame.new(basePos + Vector3.new(0, 4, 0)) * rot) + (rot.LookVector * -1.5),
		Vector3.new(12, 5, 1.5),
		Color3.fromRGB(70, 50, 90),
		Enum.Material.Fabric
	)
	-- Cushions on top.
	for i = -1, 1 do
		Common.makePlatform(
			parent,
			(CFrame.new(basePos + Vector3.new(i * 4, 3, 0)) * rot) + (rot.LookVector * 0.5),
			Vector3.new(3.5, 1, 3),
			Color3.fromRGB(180, 150, 210),
			Enum.Material.Fabric
		)
	end
end

local function buildTV(parent: Folder): Part
	local screen = Common.makePlatform(
		parent,
		CFrame.new(ORIGIN + Vector3.new(0, 12, ROOM_SIZE / 2 - 1)),
		Vector3.new(20, 11, 1),
		Color3.fromRGB(40, 30, 60),
		Enum.Material.SmoothPlastic
	) :: Part
	screen.Name = "TVScreen"

	local sg = Instance.new("SurfaceGui")
	sg.Face = Enum.NormalId.Front
	sg.LightInfluence = 0
	sg.PixelsPerStud = 60
	sg.Parent = screen

	-- Fake "feed" lines in 3 stacked rows, like watching a TV with social media on it.
	local lines = {
		{ "@maya21 just posted a vid", Color3.fromRGB(80, 200, 255) },
		{ "@user_4729: 'hello friend'", Color3.fromRGB(255, 130, 200) },
		{ "@kai_b: 'lets go to the diner'", Color3.fromRGB(255, 220, 80) },
	}
	for i, line in lines do
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Position = UDim2.fromScale(0.05, (i - 1) * 0.33)
		label.Size = UDim2.fromScale(0.9, 0.3)
		label.Text = line[1]
		label.TextColor3 = line[2]
		label.TextScaled = true
		label.Font = Enum.Font.GothamBold
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.Parent = sg
	end

	-- Stand for the TV.
	Common.makePlatform(
		parent,
		CFrame.new(ORIGIN + Vector3.new(0, 5, ROOM_SIZE / 2 - 3)),
		Vector3.new(8, 10, 2),
		Color3.fromRGB(60, 50, 70),
		Enum.Material.Slate
	)
	return screen
end

local function buildCounter(parent: Folder)
	local basePos = ORIGIN + Vector3.new(-ROOM_SIZE / 2 + 8, 0, 0)
	-- Counter top + base.
	Common.makePlatform(
		parent,
		CFrame.new(basePos + Vector3.new(0, 2, 0)),
		Vector3.new(4, 4, 16),
		Color3.fromRGB(180, 160, 140),
		Enum.Material.Wood
	)
	Common.makePlatform(
		parent,
		CFrame.new(basePos + Vector3.new(0, 4.2, 0)),
		Vector3.new(4.5, 0.4, 16.5),
		Color3.fromRGB(60, 50, 40),
		Enum.Material.Slate
	)
	-- Drinks on top.
	for i = -2, 2 do
		Common.makePlatform(
			parent,
			CFrame.new(basePos + Vector3.new(0, 5.5, i * 2.5)),
			Vector3.new(1, 2.5, 1),
			Color3.fromHSV(math.random(), 0.6, 0.9),
			Enum.Material.Glass
		)
	end
end

local function buildLamps(parent: Folder)
	for _, sign in { -1, 1 } do
		local pos = ORIGIN + Vector3.new(sign * (ROOM_SIZE / 2 - 4), 6, ROOM_SIZE / 2 - 4)
		Common.makePlatform(
			parent,
			CFrame.new(pos),
			Vector3.new(0.5, 12, 0.5),
			Color3.fromRGB(40, 30, 50),
			Enum.Material.Slate
		)
		local bulb = Common.makePlatform(
			parent,
			CFrame.new(pos + Vector3.new(0, 7, 0)),
			Vector3.new(2.5, 1.5, 2.5),
			Color3.fromRGB(255, 220, 130),
			Enum.Material.Neon
		)
		local pl = Instance.new("PointLight")
		pl.Brightness = 1.8
		pl.Range = 22
		pl.Color = Color3.fromRGB(255, 220, 150)
		pl.Parent = bulb
	end
end

function BotHunt.build(workspaceFolder: Folder): BotHuntRefs
	local root = Instance.new("Folder")
	root.Name = "BotHuntMap"
	root.Parent = workspaceFolder

	buildFloor(root)
	buildWalls(root)
	-- Two couches facing the TV.
	buildCouch(root, ORIGIN + Vector3.new(-8, 0, -10), 0)
	buildCouch(root, ORIGIN + Vector3.new(8, 0, -10), 0)
	-- One couch sideways.
	buildCouch(root, ORIGIN + Vector3.new(20, 0, 8), math.rad(90))
	local tvScreen = buildTV(root)
	buildCounter(root)
	buildLamps(root)

	return {
		root = root,
		spawnCFrame = CFrame.new(ORIGIN + Vector3.new(0, 4, 0)),
		tvScreen = tvScreen,
	}
end

return BotHunt
