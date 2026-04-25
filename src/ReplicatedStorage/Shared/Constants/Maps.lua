--!strict
-- Map registry. The id strings here are the contract between Hub portals,
-- match selection, and per-map server services.

local Maps = {}

Maps.HUB = "Hub"
Maps.TOWER = "Tower"
Maps.BLOCK_PARTY = "BlockParty"
Maps.FEED = "Feed"
Maps.BOT_HUNT = "BotHunt"

-- Display metadata for the hub portals + results screens.
Maps.META = {
	[Maps.TOWER] = {
		title = "DOOMSCROLL TOWER",
		subtitle = "FREE-FOR-ALL · CLIMB OUT",
		theme = "DIGITAL WELLBEING",
		blurb = "Climb past distractions. Hold the TOUCH GRASS pad for 10s to win.",
		color = Color3.fromRGB(120, 200, 90),
		minPlayers = 1,
		maxPlayers = 8,
	},
	[Maps.BLOCK_PARTY] = {
		title = "BLOCK PARTY",
		subtitle = "CO-OP · PROTECT THE FRIEND",
		theme = "CYBERBULLYING",
		blurb = "Defend a friend from trolls. Vote together on how to handle hate.",
		color = Color3.fromRGB(255, 130, 200),
		minPlayers = 1,
		maxPlayers = 4,
	},
	[Maps.FEED] = {
		title = "THE FEED",
		subtitle = "TEAM PVP · PAINT TERRITORY",
		theme = "MISINFORMATION",
		blurb = "Paint the world cyan or magenta. Hype paint fades. Truth paint stays.",
		color = Color3.fromRGB(80, 200, 255),
		minPlayers = 2,
		maxPlayers = 8,
	},
	[Maps.BOT_HUNT] = {
		title = "BOT HUNT",
		subtitle = "8P SOCIAL DEDUCTION",
		theme = "AI LITERACY",
		blurb = "Two of you are secretly bots. Mingle, investigate, vote.",
		color = Color3.fromRGB(255, 200, 80),
		minPlayers = 3,
		maxPlayers = 8,
	},
}

-- World coordinates for each map's "zone" — the hub stays at origin and
-- each map gets pushed far enough away that they don't visually clash.
Maps.ZONE_ORIGINS = {
	[Maps.HUB] = Vector3.new(0, 0, 0),
	[Maps.TOWER] = Vector3.new(2000, 0, 0),
	[Maps.BLOCK_PARTY] = Vector3.new(-2000, 0, 0),
	[Maps.FEED] = Vector3.new(0, 0, 2000),
	[Maps.BOT_HUNT] = Vector3.new(0, 0, -2000),
}

Maps.ALL = { Maps.TOWER, Maps.BLOCK_PARTY, Maps.FEED, Maps.BOT_HUNT }

return Maps
