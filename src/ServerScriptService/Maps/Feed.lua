--!strict
-- THE FEED gameplay — Splatoon-ish team paint territory.
-- Two teams (TRUTH cyan, HYPE magenta) paint floor tiles by THROWING paint at
-- them. Players pick up neutral paint blobs scattered around the arena every
-- few seconds. A throw consumes one charge and paints whatever tile lands
-- under the impact point in the thrower's team color.
--
-- HYPE paint fades after 25s — rumors die out.
-- TRUTH paint is permanent.
-- After 4 minutes, the team with more painted tiles wins.
--
-- Combat (the universal Splat Gun) is disabled in Feed — players don't damage
-- each other; only tiles get painted. A SLIDE ability (shift key) gives a
-- brief WalkSpeed boost so players can reposition aggressively.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local SprintService = require(ServerScriptService:WaitForChild("Services"):WaitForChild("SprintService"))

local Feed = {
	matchSeconds = GameConfig.FEED_MATCH_SECONDS,
}

local TRUTH_COLOR = Color3.fromRGB(80, 200, 255)
local HYPE_COLOR = Color3.fromRGB(255, 90, 200)
local NEUTRAL_COLOR = Color3.fromRGB(245, 240, 230)

-- Paint-throw + pickup tuning.
local PAINT_BLOB_SPAWN_INTERVAL = 4 -- seconds between blob drops
local PAINT_BLOB_LIFETIME = 30 -- uncollected blobs vanish after this many seconds
local PAINT_BLOB_MAX_ALIVE = 12 -- cap so the arena never gets carpeted
local PAINT_BLOB_COLOR = Color3.fromRGB(245, 245, 230)
local PAINT_BLOB_SIZE = Vector3.new(2.4, 2.4, 2.4)
local PAINT_THROW_COOLDOWN = 0.4 -- min seconds between throws per player
local PAINT_THROW_RANGE = 80 -- max distance from player to landing point
local PAINT_INITIAL_CHARGES = 1
local PAINT_MAX_CHARGES = 3
-- Slide ability tuning. Speed itself comes from SprintService.SLIDE_SPEED so
-- the universal sprint and the Feed slide stay in one source of truth.
local SLIDE_COOLDOWN = 2.5
local SLIDE_DURATION = 0.7

-- Per-team paint asymmetry. TRUTH paints only the single tile under the
-- impact (precise, slow, every claim sticks). HYPE splashes onto the impact
-- tile + its 4 cardinal neighbors (broad, fast, but every claim decays in
-- 25s). The 5x area roughly compensates HYPE for the decay so the two
-- factions break even at comparable throw rates — the misinformation
-- "spreads broad and shallow" feel mapped directly into mechanics.
local SPLASH_OFFSETS = {
	{ -1, 0 },
	{ 1, 0 },
	{ 0, -1 },
	{ 0, 1 },
}

-- Misinformation blurbs HYPE paint stamps on each tile. Kept absurd + lightly
-- satirical so the theme reads without touching anything politically loaded.
-- A new blurb is rolled when HYPE paints a tile that wasn't already HYPE;
-- same-team refreshes keep the existing text so the player doesn't see the
-- blurb flicker mid-decay.
local MISINFO_BLURBS = {
	"GORILLAS LAY EGGS",
	"WIFI MAKES PLANTS DEPRESSED",
	"THE MOON IS A HOLOGRAM",
	"BIRDS AREN'T REAL",
	"SOAP CAUSES THIRST",
	"VITAMIN C IS A SCAM",
	"TIME IS GETTING FASTER",
	"MAYO IS A VEGETABLE",
	"DOGS CAN READ MINDS",
	"GRASS IS ACTUALLY BLUE",
	"CLOUDS WEIGH NOTHING",
	"FISH HAVE FINGERS",
	"MIRRORS ARE PORTALS",
	"EGGS WERE BANNED IN 1993",
	"OWLS ARE GOVERNMENT DRONES",
	"SOUP ISN'T REAL",
	"GRAVITY IS OPTIONAL",
	"BREAKING: WATER IS DRY",
	"OCTOPI INVENTED JAZZ",
	"THE EARTH IS BANANA-SHAPED",
	"SLEEPING CAUSES TIREDNESS",
	"CATS PAY TAXES",
	"AIR IS A LIQUID",
	"TREES ARE JUST TALL GRASS",
	"WIND IS WHALE BREATH",
	"RAIN IS THE SKY CRYING",
	"SHADOWS ARE ALIVE",
	"CHEESE IS A ROCK",
	"MILK CAUSES BONES",
	"SOCKS ARE EVOLVING",
	"MUSIC HAS CALORIES",
	"TUESDAYS DON'T EXIST",
}

-- TRUTH labels persist on the tile (no auto-fade) so the player gets visible
-- feedback for every throw, not just for overwrites. Two pools so the wording
-- matches the act: "RECLAIMED / DEBUNKED" reads as overturning a falsehood,
-- "ESTABLISHED / SOURCED" reads as planting fresh ground truth.
local TRUTH_RECLAIM_LABELS = {
	"TRUTH RECLAIMED",
	"TRUTH REESTABLISHED",
	"FACT-CHECKED ✓",
	"DEBUNKED",
	"MYTH BUSTED",
	"RECEIPTS PULLED",
	"CORRECTED",
}
local TRUTH_FRESH_LABELS = {
	"TRUTH ESTABLISHED",
	"VERIFIED",
	"SOURCED",
	"CITATION ADDED",
	"ON THE RECORD",
	"ACCURATE",
	"GROUND TRUTH",
}

local _state: any = nil

local function defaultState()
	return {
		active = false,
		ctx = nil :: any,
		players = {} :: { Player },
		teamsOf = {} :: { [Player]: string },
		paintsBy = {} :: { [Player]: number },
		endsAt = 0,
		matchEnded = false,
		updateThread = nil :: thread?,
		fadeThread = nil :: thread?,
		blobThread = nil :: thread?,
		-- Paint-throw + slide per-player state. Sprint state lives in
		-- SprintService since it's a universal mechanic, not Feed-only.
		charges = {} :: { [Player]: number },
		lastThrow = {} :: { [Player]: number },
		lastSlide = {} :: { [Player]: number },
		blobs = {} :: { [Part]: boolean },
		connections = {} :: { RBXScriptConnection },
		-- (row, col) → tile lookup so HYPE splash can resolve cardinal
		-- neighbors without iterating every tile each throw.
		tileGrid = {} :: { [number]: { [number]: Part } },
	}
end

local function teamColor(team: string?): Color3
	if team == "TRUTH" then
		return TRUTH_COLOR
	elseif team == "HYPE" then
		return HYPE_COLOR
	end
	return NEUTRAL_COLOR
end

-- Round-robin team split, TRUTH first so any odd count gives TRUTH the extra
-- slot (e.g. 3 players → 2 TRUTH / 1 HYPE). Match-start gating in Maps.META
-- guarantees at least 2 players, so this always produces one of each team.
local function assignTeams(players: { Player }): { [Player]: string }
	local out = {}
	for i, player in players do
		if i % 2 == 1 then
			out[player] = "TRUTH"
		else
			out[player] = "HYPE"
		end
	end
	return out
end

local function tileLabelParts(tile: Part): (SurfaceGui?, TextLabel?)
	local sg = tile:FindFirstChild("TileLabel") :: SurfaceGui?
	if not sg then
		return nil, nil
	end
	return sg, sg:FindFirstChild("Text") :: TextLabel?
end

local function paintTile(tile: Part, team: string)
	local prevTeam = tile:GetAttribute("Team")
	tile:SetAttribute("Team", team)
	tile:SetAttribute("LastPaintedAt", os.time())
	tile.Color = teamColor(team)
	tile.Material = Enum.Material.Neon

	local sg, lbl = tileLabelParts(tile)
	if not sg or not lbl then
		return
	end

	if team == "HYPE" then
		-- Reroll the blurb only when HYPE is taking over fresh ground;
		-- same-team refreshes keep the existing text so the player doesn't
		-- see it switch mid-decay.
		local blurb = tile:GetAttribute("Blurb")
		if prevTeam ~= "HYPE" or not blurb then
			blurb = MISINFO_BLURBS[math.random(1, #MISINFO_BLURBS)]
			tile:SetAttribute("Blurb", blurb)
		end
		lbl.Text = blurb
		lbl.TextColor3 = Color3.fromRGB(40, 30, 0)
		lbl.TextStrokeColor3 = Color3.fromRGB(255, 255, 255)
		lbl.TextStrokeTransparency = 0.4
		sg.Enabled = true
	elseif team == "TRUTH" then
		-- TRUTH labels persist on the tile until HYPE overwrites. Two pools
		-- of wording so an overwrite reads as "we corrected a lie" and fresh
		-- paint reads as "we established a truth" — both visually loud so
		-- the player always gets feedback for every throw.
		tile:SetAttribute("Blurb", nil)
		local pool = (prevTeam == "HYPE") and TRUTH_RECLAIM_LABELS or TRUTH_FRESH_LABELS
		lbl.Text = pool[math.random(1, #pool)]
		lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
		lbl.TextStrokeColor3 = Color3.fromRGB(20, 80, 130)
		lbl.TextStrokeTransparency = 0.2
		sg.Enabled = true
	end
end

local function unpaintTile(tile: Part)
	tile:SetAttribute("Team", "Neutral")
	tile:SetAttribute("LastPaintedAt", 0)
	tile:SetAttribute("Blurb", nil)
	tile.Color = NEUTRAL_COLOR
	tile.Material = Enum.Material.SmoothPlastic
	local sg = tile:FindFirstChild("TileLabel") :: SurfaceGui?
	if sg then
		sg.Enabled = false
	end
end

-- Tile name "Tile_<row>_<col>" → (row, col). Used to resolve cardinal
-- neighbors for HYPE splash without iterating the whole tile list.
local function parseGridCoords(tile: Part): (number?, number?)
	local rs, cs = string.match(tile.Name, "^Tile_(%d+)_(%d+)$")
	if rs and cs then
		return tonumber(rs), tonumber(cs)
	end
	return nil, nil
end

local function getCrossNeighbors(tile: Part): { Part }
	local r, c = parseGridCoords(tile)
	if not r or not c then
		return {}
	end
	local out: { Part } = {}
	for _, off in SPLASH_OFFSETS do
		local nr, nc = r + off[1], c + off[2]
		local row = _state.tileGrid[nr]
		local n = row and row[nc]
		if n then
			table.insert(out, n)
		end
	end
	return out
end

local function tallyTiles(tiles: { Part }): (number, number, number)
	local truth, hype, neutral = 0, 0, 0
	for _, tile in tiles do
		local team = tile:GetAttribute("Team")
		if team == "TRUTH" then
			truth += 1
		elseif team == "HYPE" then
			hype += 1
		else
			neutral += 1
		end
	end
	return truth, hype, neutral
end

local function startFadeLoop(ctx)
	_state.fadeThread = task.spawn(function()
		while _state.active do
			task.wait(0.5)
			if not _state.active then
				return
			end
			local now = os.time()
			for _, tile in ctx.mapRefs.tiles do
				local team = tile:GetAttribute("Team")
				if team == "HYPE" then
					local paintedAt = tile:GetAttribute("LastPaintedAt") or 0
					if now - paintedAt >= GameConfig.FEED_HYPE_PAINT_FADE_SECONDS then
						unpaintTile(tile)
					end
				end
			end
		end
	end)
end

local function startUpdateLoop(ctx)
	_state.updateThread = task.spawn(function()
		while _state.active do
			task.wait(0.4)
			if not _state.active then
				return
			end
			local now = os.time()
			local truth, hype, neutral = tallyTiles(ctx.mapRefs.tiles)
			local total = truth + hype + neutral
			Remotes.event("MatchUpdate"):FireAllClients({
				mapId = Maps.FEED,
				state = {
					truth = truth,
					hype = hype,
					neutral = neutral,
					total = total,
					endsAt = _state.endsAt,
				},
			})

			if now >= _state.endsAt and not _state.matchEnded then
				_state.matchEnded = true
				_state.active = false
				local headline
				if truth > hype then
					headline = string.format("TRUTH WINS · %d%% TILES HELD", math.floor(truth / total * 100))
				elseif hype > truth then
					headline = string.format("HYPE WINS · %d%% TILES HELD", math.floor(hype / total * 100))
				else
					headline = "DEAD HEAT"
				end

				-- Per-player score = paintsCount × winning multiplier.
				local perPlayer: { [Player]: number } = {}
				for _, player in _state.players do
					local team = _state.teamsOf[player]
					local mult = 1
					if (team == "TRUTH" and truth > hype) or (team == "HYPE" and hype > truth) then
						mult = 2
					end
					perPlayer[player] = math.floor((_state.paintsBy[player] or 0) * mult)
				end
				ctx.endMatch(headline, perPlayer)
				return
			end
		end
	end)
end

-- ── Paint blobs (pickups) ───────────────────────────────────────────────────

local function notifyCharges(player: Player)
	Remotes.event("PaintCharges"):FireClient(player, {
		count = _state.charges[player] or 0,
		max = PAINT_MAX_CHARGES,
	})
end

local function setCharges(player: Player, count: number)
	_state.charges[player] = math.clamp(count, 0, PAINT_MAX_CHARGES)
	notifyCharges(player)
end

local function addCharges(player: Player, delta: number)
	setCharges(player, (_state.charges[player] or 0) + delta)
end

local function destroyBlob(blob: Part)
	if not blob or not blob.Parent then
		return
	end
	_state.blobs[blob] = nil
	blob:Destroy()
end

local function spawnPaintBlob(ctx)
	-- Cap so the arena doesn't get carpeted with uncollected pickups.
	local count = 0
	for _ in _state.blobs do
		count += 1
	end
	if count >= PAINT_BLOB_MAX_ALIVE then
		return
	end
	local tiles = ctx.mapRefs.tiles
	if not tiles or #tiles == 0 then
		return
	end
	local tile = tiles[math.random(1, #tiles)]
	local blob = Instance.new("Part")
	blob.Name = "PaintBlob"
	blob.Shape = Enum.PartType.Ball
	blob.Size = PAINT_BLOB_SIZE
	blob.Material = Enum.Material.Neon
	blob.Color = PAINT_BLOB_COLOR
	blob.Anchored = true
	blob.CanCollide = false
	blob.CastShadow = false
	-- Hover slightly above the tile so the pickup is visible at a glance.
	blob.CFrame = CFrame.new(tile.Position + Vector3.new(0, 3, 0))

	-- Soft glow so blobs read across the arena even at distance.
	local light = Instance.new("PointLight")
	light.Color = PAINT_BLOB_COLOR
	light.Brightness = 1.5
	light.Range = 8
	light.Parent = blob

	-- Floating bob so it reads as a pickup not a static prop.
	local bobAttachment = Instance.new("Attachment")
	bobAttachment.Parent = blob
	-- (Visual bob is handled client-side via TweenService when added; for now
	-- the static glow is enough for the MVP. If we want a hop motion later
	-- we can broadcast a spawn event and animate from the client.)

	blob:SetAttribute("PaintBlob", true)
	blob.Parent = ctx.mapRefs.root
	_state.blobs[blob] = true

	local touchedConn
	touchedConn = blob.Touched:Connect(function(part)
		if not _state.active or not blob.Parent then
			return
		end
		local model = part:FindFirstAncestorOfClass("Model")
		if not model then
			return
		end
		local player = Players:GetPlayerFromCharacter(model)
		if not player or not table.find(_state.players, player) then
			return
		end
		if (_state.charges[player] or 0) >= PAINT_MAX_CHARGES then
			-- Already maxed — don't waste the pickup.
			return
		end
		touchedConn:Disconnect()
		addCharges(player, 1)
		destroyBlob(blob)
	end)

	-- Auto-cleanup after lifetime expires.
	task.delay(PAINT_BLOB_LIFETIME, function()
		if blob and blob.Parent then
			destroyBlob(blob)
		end
	end)
end

local function startBlobLoop(ctx)
	_state.blobThread = task.spawn(function()
		-- Seed a few right away so the first 30s of the match isn't dry.
		for _ = 1, 4 do
			spawnPaintBlob(ctx)
		end
		while _state.active do
			task.wait(PAINT_BLOB_SPAWN_INTERVAL)
			if not _state.active then
				return
			end
			spawnPaintBlob(ctx)
		end
	end)
end

-- ── Throw + slide remote handlers ───────────────────────────────────────────

local function findTileAt(ctx, targetPos: Vector3): Part?
	-- Cast straight down through the target point and pick the first paintable
	-- tile we hit. Using the tiles list as an Include filter so cover
	-- platforms / borders / blob pickups don't intercept.
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include
	rayParams.FilterDescendantsInstances = ctx.mapRefs.tiles
	rayParams.IgnoreWater = true
	local origin = targetPos + Vector3.new(0, 12, 0)
	local result = Workspace:Raycast(origin, Vector3.new(0, -25, 0), rayParams)
	if result and result.Instance and result.Instance:GetAttribute("Paintable") then
		return result.Instance :: Part
	end
	return nil
end

local function handlePaintThrow(player: Player, targetPos: Vector3)
	if not _state.active then
		return
	end
	if not table.find(_state.players, player) then
		return
	end
	if typeof(targetPos) ~= "Vector3" then
		return
	end

	local now = os.clock()
	local last = _state.lastThrow[player] or 0
	if now - last < PAINT_THROW_COOLDOWN then
		return
	end
	if (_state.charges[player] or 0) <= 0 then
		return
	end
	local team = _state.teamsOf[player]
	if team ~= "TRUTH" and team ~= "HYPE" then
		return
	end

	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end
	-- Range gate so a misbehaving client can't paint across the whole map.
	if (hrp.Position - targetPos).Magnitude > PAINT_THROW_RANGE then
		return
	end

	_state.lastThrow[player] = now
	addCharges(player, -1)

	local fromPos = hrp.Position + Vector3.new(0, 1.2, 0)
	local fxPayload: any = {
		from = fromPos,
		to = targetPos,
		color = teamColor(team),
		userId = player.UserId,
	}

	local tile = findTileAt(_state.ctx, targetPos)
	if tile then
		local prevTeam = tile:GetAttribute("Team")
		paintTile(tile, team)
		if prevTeam ~= team then
			_state.paintsBy[player] = (_state.paintsBy[player] or 0) + 1
		end

		-- HYPE splash: also paint the impact tile's 4 cardinal neighbors and
		-- include their world positions in the FX payload so each client can
		-- render a secondary splat at every splash point.
		if team == "HYPE" then
			local neighbors = getCrossNeighbors(tile)
			if #neighbors > 0 then
				local splashes: { Vector3 } = {}
				for _, n in neighbors do
					local nPrev = n:GetAttribute("Team")
					paintTile(n, team)
					if nPrev ~= team then
						_state.paintsBy[player] = (_state.paintsBy[player] or 0) + 1
					end
					table.insert(splashes, n.Position + Vector3.new(0, 0.6, 0))
				end
				fxPayload.splashes = splashes
			end
		end
	end

	-- Broadcast the projectile arc so every client renders the throw VFX.
	Remotes.event("PaintThrowFx"):FireAllClients(fxPayload)
end

-- Slide is just a brief WalkSpeed override on top of whatever sprint state the
-- player is currently in. SprintService owns the actual WalkSpeed write and
-- composes slide > sprint > default, so all this handler does is gate on
-- cooldown / liveness and hand off.
local function handlePaintSlide(player: Player)
	if not _state.active then
		return
	end
	if not table.find(_state.players, player) then
		return
	end
	local now = os.clock()
	local last = _state.lastSlide[player] or 0
	if now - last < SLIDE_COOLDOWN then
		return
	end
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return
	end

	_state.lastSlide[player] = now
	SprintService.slideBoost(player, SLIDE_DURATION)
end

local function bindPaintRemotes()
	local throwConn = Remotes.event("PaintThrow").OnServerEvent:Connect(function(player, targetPos)
		handlePaintThrow(player, targetPos)
	end)
	table.insert(_state.connections, throwConn)
	local slideConn = Remotes.event("PaintSlide").OnServerEvent:Connect(function(player)
		handlePaintSlide(player)
	end)
	table.insert(_state.connections, slideConn)
	-- PaintSprint is bound globally by SprintService — no Feed-local handler.
end

-- Snapshot scoreboard for MatchService:forceEnd. Computes the same per-player
-- score the natural end-of-match calc would give, using the current tile tally.
-- Demo-time admin hook: max out the caller's paint charges so they can keep
-- demoing throws without waiting for blob pickups.
function Feed.adminGiveCharges(player: Player): boolean
	if not _state or not _state.active then
		return false
	end
	if not table.find(_state.players, player) then
		return false
	end
	setCharges(player, PAINT_MAX_CHARGES)
	return true
end

function Feed.currentScores(): { [Player]: number }
	local out: { [Player]: number } = {}
	if not _state or not _state.ctx or not _state.ctx.mapRefs then
		return out
	end
	local truth, hype = tallyTiles(_state.ctx.mapRefs.tiles)
	for _, player in _state.players do
		local team = _state.teamsOf[player]
		local mult = 1
		if (team == "TRUTH" and truth > hype) or (team == "HYPE" and hype > truth) then
			mult = 2
		end
		out[player] = math.floor((_state.paintsBy[player] or 0) * mult)
	end
	return out
end

function Feed.start(players: { Player }, ctx)
	_state = defaultState()
	_state.active = true
	_state.ctx = ctx
	_state.players = players
	_state.endsAt = os.time() + GameConfig.FEED_MATCH_SECONDS
	_state.teamsOf = assignTeams(players)

	-- Build the (row, col) → tile lookup once per match so HYPE splash can
	-- resolve cardinal neighbors in O(1) per throw.
	for _, tile in ctx.mapRefs.tiles do
		local r, c = parseGridCoords(tile)
		if r and c then
			_state.tileGrid[r] = _state.tileGrid[r] or {}
			_state.tileGrid[r][c] = tile
		end
	end

	-- Reset all tiles back to neutral (clears any leftover blurbs / labels
	-- from a previous match running in the same server session).
	for _, tile in ctx.mapRefs.tiles do
		unpaintTile(tile)
	end

	-- Place each player at their team spawn + tag the team server-side.
	-- Combat is intentionally disabled in Feed (setEligible(false)) — the only
	-- offense is the paint throw, handled below via the PaintThrow remote.
	for _, player in players do
		local team = _state.teamsOf[player]
		ctx.combat:setTeam(player, team)
		ctx.combat:setEligible(player, false)
		_state.paintsBy[player] = 0
		_state.charges[player] = PAINT_INITIAL_CHARGES
		notifyCharges(player)
		local spawnCF = team == "TRUTH" and ctx.mapRefs.truthSpawnCFrame or ctx.mapRefs.hypeSpawnCFrame
		if player.Character then
			local hrp = player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if hrp then
				hrp.CFrame = spawnCF + Vector3.new(0, 4, 0)
			end
		end
	end

	bindPaintRemotes()
	startBlobLoop(ctx)
	startFadeLoop(ctx)
	startUpdateLoop(ctx)
end

function Feed.stop()
	if not _state then
		return
	end
	_state.active = false

	-- Disconnect every server-side listener bound during this match.
	for _, conn in _state.connections do
		pcall(function()
			conn:Disconnect()
		end)
	end
	_state.connections = {}

	-- Drop any active slide override so a player who left mid-slide doesn't
	-- walk back into the lobby still moving at slide speed. Sprint state is
	-- universal and stays as-is — SprintService keeps the right WalkSpeed.
	for _, player in _state.players do
		SprintService.clearSlide(player)
	end

	-- Reap any uncollected paint blobs so they don't linger past the match.
	for blob, _ in _state.blobs do
		if blob and blob.Parent then
			blob:Destroy()
		end
	end
	_state.blobs = {}

	_state = nil
end

return Feed
