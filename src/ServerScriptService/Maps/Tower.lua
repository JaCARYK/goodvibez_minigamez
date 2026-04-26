--!strict
-- Tower gameplay — FFA. Climb past hazards, hold the TOUCH GRASS pad for 10s.
-- Score = cumulative seconds spent on the pad. First to 10s wins outright.
-- If the round timer expires first, highest pad-time wins.
--
-- Per-floor mechanics:
--   SHORTS         — "blackhole" pillar in the center with two animated phone
--                    feeds. A constant inward pull drags you toward the kill
--                    core; standing still or fighting weakly = sucked in =
--                    instant death + respawn at tower spawn.
--   COMMENTS / NOTIFICATIONS — falling social-media hazards (CRINGE / L+RATIO /
--                              WHO ASKED / DIDN'T ASK), spawn rate escalates as
--                              the match progresses.
--   NOTIFICATIONS  — red banner panels periodically pop up + block sightlines.
--   REELS          — slippery; standing still slides you outward off the edge.
--   GRASS          — calm reward layer with the capture pad.
--
-- Death handling: dying respawns you at the tower spawn (not the lobby), so
-- you can keep climbing for the rest of the match.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local Tower = {
	matchSeconds = GameConfig.TOWER_MATCH_SECONDS,
}

-- Floor index lookup — must stay in sync with the FLOORS table in MapBuilders/Tower.
-- (1=SPAWN, 2=SHORTS, 3=COMMENTS, 4=NOTIFICATIONS, 5=GRASS).
local FLOOR_SHORTS = 2
local FLOOR_GRASS = 5

-- SHORTS gravity. Each frame the player's horizontal velocity is blended
-- toward an inward target — ~73% retains current motion, ~27% drags toward
-- the core at SHORTS_PULL_SPEED. Falloff ramps the pull up to 2.6× the base
-- near the core for the blackhole feel. Reduced from a stronger setting so
-- the floor is actually traversable on first try without sprinting.
local SHORTS_PULL_SPEED = 15
local SHORTS_PULL_BIAS = 0.27
local SHORTS_FALLOFF_REACH = 28 -- studs from core where falloff is 1×
local SHORTS_FALLOFF_PEAK = 2.6 -- multiplier when distance ≈ 0
local FLOOR_PROXIMITY_Y_RANGE = 10 -- a player is "on" a floor if they're within +0..+10 of its top

-- Hazard catalog. Each entry's PART is shaped like the meme it represents —
-- emoji hazards are flat round coins (cylinder PartType, faces on +X / -X);
-- L+RATIO is a wide text-banner; WHO ASKED is a tall narrow pillar that
-- silhouettes as a question-mark proportion. The label sits on the part's
-- visible faces (no floating BillboardGui).
local SHAPE_COIN = "coin"
local SHAPE_BANNER = "banner"
local SHAPE_PILLAR = "pillar"

local HAZARDS = {
	{
		kind = "CRINGE",
		display = "🤣",
		labelText = "CRINGE",
		shape = SHAPE_COIN,
		bg = Color3.fromRGB(255, 220, 70),
		fg = Color3.fromRGB(40, 30, 0),
	},
	{
		kind = "FLOP",
		display = "👎",
		labelText = "FLOP",
		shape = SHAPE_COIN,
		bg = Color3.fromRGB(120, 130, 160),
		fg = Color3.fromRGB(20, 20, 35),
	},
	{
		kind = "DIDNT_ASK",
		display = "😡",
		labelText = "DIDN'T ASK",
		shape = SHAPE_COIN,
		bg = Color3.fromRGB(255, 80, 80),
		fg = Color3.fromRGB(255, 255, 240),
	},
	{
		kind = "WHO_ASKED",
		display = "?",
		labelText = "WHO ASKED",
		shape = SHAPE_PILLAR,
		bg = Color3.fromRGB(255, 90, 200),
		fg = Color3.fromRGB(255, 255, 255),
	},
	{
		kind = "L_RATIO",
		display = "L+RATIO",
		labelText = "L+RATIO",
		shape = SHAPE_BANNER,
		bg = Color3.fromRGB(80, 110, 255),
		fg = Color3.fromRGB(255, 255, 255),
	},
}

-- One-time per-floor reward when a player FIRST steps onto a new floor in a
-- match. Tracked per-player so dying + climbing back up doesn't re-trigger.
local LEVEL_REWARD_POINTS = 100
-- Each award is the celebration for the level the player JUST FINISHED.
-- It fires when they reach the NEXT floor — e.g., touching COMMENTS celebrates
-- escaping SHORTS, touching NOTIFICATIONS celebrates dodging the haters, etc.
-- Reaching SHORTS itself is no longer a reward — they haven't done anything
-- yet at that point. The TOUCHED GRASS celebration is reserved for the
-- match-end headline ("X TOUCHED GRASS!") since that's the actual win.
local LEVEL_AWARDS = {
	[3] = "GOOD JOB ESCAPING THE DOOMSCROLLING TRAP!",
	[4] = "GOOD JOB DODGING THE HATERS!",
	[5] = "GOOD JOB TUNING OUT THE NOTIFICATIONS!",
}

local _state: any = {
	active = false,
	padHold = {} :: { [Player]: number },
	onPad = {} :: { [Player]: boolean },
	endsAt = 0,
	startedAt = 0,
	connections = {} :: { RBXScriptConnection },
	hazardThread = nil :: thread?,
	updateThread = nil :: thread?,
	mechanicsThread = nil :: thread?,
	ctx = nil :: any,
	players = {} :: { Player },
	winner = nil :: Player?,
	savedRespawnTime = nil :: number?,
	-- Per-player one-shot rewards for first-time floor reaches.
	floorsReached = {} :: { [Player]: { [number]: boolean } },
	bonusScore = {} :: { [Player]: number },
	-- NOTIFICATIONS engagement: which banner each player is currently stuck on,
	-- + their saved movement state to restore on dismiss.
	engagedBanner = {} :: { [Player]: Part },
	savedWalkSpeed = {} :: { [Player]: number },
	savedJumpPower = {} :: { [Player]: number },
	-- Last music zone we told each client they were in. We only fire on
	-- transitions so the AudioController doesn't crossfade every Touched event.
	musicZone = {} :: { [Player]: string },
}

local function disconnectAll()
	for _, c in _state.connections do
		pcall(function()
			c:Disconnect()
		end)
	end
	_state.connections = {}
end

-- ── Hazard objects ──────────────────────────────────────────────────────────

local function buildHazardFace(parent: Part, face: Enum.NormalId, hazard, isCoin: boolean)
	local sg = Instance.new("SurfaceGui")
	sg.Face = face
	sg.LightInfluence = 0
	-- Crisp at close range — these things tumble right past the player's face.
	sg.PixelsPerStud = 150
	sg.AlwaysOnTop = false
	sg.Parent = parent

	-- Coin-shaped hazards (cylinder PartType) get a circular UI plate so the
	-- emoji reads as if it's etched on a round token rather than a square
	-- billboard. Banner / pillar shapes leave the plate rectangular so the
	-- text fills their full proportion.
	local plate = Instance.new("Frame")
	plate.Size = UDim2.fromScale(1, 1)
	plate.BackgroundColor3 = hazard.bg
	plate.BorderSizePixel = 0
	-- Banners + pillars clip oversized text so it doesn't bleed past the
	-- part's edges. Coins don't need clipping — the round face culls the
	-- corner overflow naturally.
	plate.ClipsDescendants = not isCoin
	plate.Parent = sg
	if isCoin then
		local plateCorner = Instance.new("UICorner")
		plateCorner.CornerRadius = UDim.new(1, 0)
		plateCorner.Parent = plate
	end

	local txt = Instance.new("TextLabel")
	txt.BackgroundTransparency = 1
	txt.AnchorPoint = Vector2.new(0.5, 0.5)
	txt.Position = UDim2.fromScale(0.5, 0.5)
	-- Why oversize the label?
	-- TextScaled fits the GLYPH'S EM-SQUARE inside the TextLabel bounds, but
	-- emojis and most fonts only fill ~55–70% of their em-square — the rest
	-- is built-in padding (ascender / descender / side-bearings). Sizing the
	-- label larger than the plate pushes that padding into the (invisible)
	-- corners outside the visible face, so the actual glyph fills the part.
	-- Tuned per shape:
	--   Coin   1.7× — emoji em-square has the most padding; round face culls overflow.
	--   Banner 1.25× — "L+RATIO" needs to stay legible end-to-end, only modest oversize.
	--   Pillar 1.6× — "?" is single-char, can absorb large oversize and fill the pillar vertically.
	local scale: number
	if isCoin then
		scale = 1.7
	elseif hazard.shape == SHAPE_PILLAR then
		scale = 1.6
	else
		scale = 1.25
	end
	txt.Size = UDim2.fromScale(scale, scale)
	txt.Text = hazard.display
	txt.TextColor3 = hazard.fg
	txt.TextScaled = true
	-- LuckiestGuy doesn't render emoji glyphs; GothamBold has the emoji
	-- fallback chain so 🤣 / 👎 / 😡 render properly. L+RATIO + WHO ASKED
	-- (text-only) keep the punchy LuckiestGuy display font.
	txt.Font = (hazard.shape == SHAPE_COIN) and Enum.Font.GothamBold or Enum.Font.LuckiestGuy
	-- Light stroke for legibility against the colored plate without shrinking
	-- the visible glyph.
	txt.TextStrokeTransparency = 0.5
	txt.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	txt.Parent = plate
end

-- Per-shape geometry. Coins are cylinder PartType (round faces on ±X);
-- banners + pillars are rectangular blocks (faces on Front/Back). All three
-- share the tumbling, damage, and cleanup behavior. Sizes are bumped from the
-- earlier set so the icons read clearly even from across the floor.
local SHAPE_GEOMETRY = {
	[SHAPE_COIN] = {
		size = Vector3.new(0.7, 8, 8), -- 8-stud diameter coin (was 5)
		shape = Enum.PartType.Cylinder,
		faces = { Enum.NormalId.Right, Enum.NormalId.Left },
	},
	[SHAPE_BANNER] = {
		size = Vector3.new(13, 4.2, 0.6), -- big chunky banner so L+RATIO is unmissable
		shape = Enum.PartType.Block,
		faces = { Enum.NormalId.Front, Enum.NormalId.Back },
	},
	[SHAPE_PILLAR] = {
		size = Vector3.new(3.4, 8, 0.6), -- tall narrow pillar — silhouettes as a ?
		shape = Enum.PartType.Block,
		faces = { Enum.NormalId.Front, Enum.NormalId.Back },
	},
}

local function spawnHazard(zoneCFrame: CFrame, parent: Instance)
	local hazard = HAZARDS[math.random(1, #HAZARDS)]
	local geom = SHAPE_GEOMETRY[hazard.shape] or SHAPE_GEOMETRY[SHAPE_COIN]

	local part = Instance.new("Part")
	part.Name = "Hazard_" .. hazard.kind
	part.Size = geom.size
	part.Shape = geom.shape
	local jitter = Vector3.new(math.random(-15, 15), 0, math.random(-15, 15))
	part.CFrame = zoneCFrame + jitter
	part.Anchored = false
	part.CanCollide = true
	part.Material = Enum.Material.SmoothPlastic
	part.Color = hazard.bg
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	-- Random tumble so they don't all land flat.
	part.AssemblyAngularVelocity =
		Vector3.new((math.random() - 0.5) * 6, (math.random() - 0.5) * 6, (math.random() - 0.5) * 6)
	part.Parent = parent

	local isCoin = hazard.shape == SHAPE_COIN
	for _, face in geom.faces do
		buildHazardFace(part, face, hazard, isCoin)
	end

	-- Floating kind label. Tightly capped MaxDistance + AlwaysOnTop=false so
	-- the label only renders when the player is on the same floor — line of
	-- sight is required (floors above/below occlude it) and at >40 studs the
	-- label vanishes entirely. Keeps these out of the lobby + other zones.
	local label = Instance.new("BillboardGui")
	label.Name = "HazardLabel"
	label.Adornee = part
	label.Size = UDim2.fromOffset(170, 38)
	label.AlwaysOnTop = false
	label.MaxDistance = 40
	label.LightInfluence = 0
	label.StudsOffsetWorldSpace = Vector3.new(0, 4, 0)
	label.Parent = part
	local labelTxt = Instance.new("TextLabel")
	labelTxt.BackgroundTransparency = 1
	labelTxt.Size = UDim2.fromScale(1, 1)
	labelTxt.Text = hazard.labelText
	labelTxt.TextColor3 = Color3.fromRGB(255, 255, 255)
	labelTxt.TextScaled = true
	labelTxt.Font = Enum.Font.LuckiestGuy
	labelTxt.TextStrokeTransparency = 0
	labelTxt.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	labelTxt.Parent = label

	local damageGuard = {} :: { [Humanoid]: boolean }
	part.Touched:Connect(function(other)
		local model = other:FindFirstAncestorOfClass("Model")
		local hum = model and model:FindFirstChildOfClass("Humanoid")
		if hum and not damageGuard[hum] and hum.Health > 0 then
			damageGuard[hum] = true
			hum:TakeDamage(GameConfig.TOWER_HAZARD_DAMAGE)
			task.delay(0.5, function()
				damageGuard[hum] = nil
			end)
		end
	end)

	task.delay(8, function()
		if part and part.Parent then
			part:Destroy()
		end
	end)
end

local function hazardSpawnInterval(): number
	-- Escalate from a 1.7s opening pace down to 0.5s by match end. Bumped
	-- from the previous 2.6→0.8 range (~35% more spawns at every point in
	-- the match) so level 2 actually feels like a hate barrage.
	local elapsed = math.max(0, os.clock() - _state.startedAt)
	local total = math.max(1, GameConfig.TOWER_MATCH_SECONDS)
	local progress = math.clamp(elapsed / total, 0, 1)
	local startInterval = 1.7
	local endInterval = 0.5
	return startInterval + (endInterval - startInterval) * progress
end

local function startHazardLoop(ctx)
	_state.hazardThread = task.spawn(function()
		while _state.active do
			task.wait(hazardSpawnInterval())
			if not _state.active then
				return
			end
			local zones = ctx.mapRefs.hazardZones
			if zones and #zones > 0 then
				local zoneCF = zones[math.random(1, #zones)]
				spawnHazard(zoneCF, ctx.mapRefs.root)
			end
		end
	end)
end

-- ── NOTIFICATIONS press-E-to-ignore engagement ──────────────────────────────

-- Walking into a notification banner freezes the player (WalkSpeed = 0,
-- JumpPower = 0) and pushes a "PRESS [E] TO IGNORE" prompt to their client.
-- The dismiss remote restores movement and disables the banner. Players can
-- only be engaged with one banner at a time; further banner Touched events
-- are ignored while engaged.
local function engagePlayerWithBanner(player: Player, banner: Part)
	if _state.engagedBanner[player] then
		return
	end
	local char = player.Character
	if not char then
		return
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return
	end
	_state.engagedBanner[player] = banner
	_state.savedWalkSpeed[player] = hum.WalkSpeed
	_state.savedJumpPower[player] = hum.JumpPower
	hum.WalkSpeed = 0
	hum.JumpPower = 0
	Remotes.event("NotificationEngage"):FireClient(player, {
		text = banner:GetAttribute("LabelText") or "NOTIFICATION",
	})
end

local function releasePlayerFromBanner(player: Player, dismissBanner: boolean)
	local banner = _state.engagedBanner[player]
	if not banner then
		return
	end
	_state.engagedBanner[player] = nil
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum then
		hum.WalkSpeed = _state.savedWalkSpeed[player] or 16
		hum.JumpPower = _state.savedJumpPower[player] or 50
	end
	_state.savedWalkSpeed[player] = nil
	_state.savedJumpPower[player] = nil
	if dismissBanner and banner and banner.Parent then
		banner.Transparency = 1
		banner.CanCollide = false
		banner:SetAttribute("Dismissed", true)
	end
end

local function bindNotificationBanners(ctx)
	local banners = ctx.mapRefs.notificationBanners
	if not banners then
		return
	end
	for _, banner in banners do
		local conn = banner.Touched:Connect(function(part)
			if not _state.active or banner:GetAttribute("Dismissed") then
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
			engagePlayerWithBanner(player, banner)
		end)
		table.insert(_state.connections, conn)
	end

	-- Listen for client press-E to dismiss the engaged banner.
	local dismissConn = Remotes.event("NotificationDismiss").OnServerEvent:Connect(function(player)
		if not _state.active or not table.find(_state.players, player) then
			return
		end
		releasePlayerFromBanner(player, true)
	end)
	table.insert(_state.connections, dismissConn)
end

-- ── Floor proximity (TikTok slow + Reels push) ──────────────────────────────

local function isOverFloor(playerPos: Vector3, floor: Part?): boolean
	if not floor then
		return false
	end
	local floorTop = floor.Position.Y + floor.Size.Y / 2
	local relativeY = playerPos.Y - floorTop
	if relativeY < -1 or relativeY > FLOOR_PROXIMITY_Y_RANGE then
		return false
	end
	local halfX = floor.Size.X / 2
	local halfZ = floor.Size.Z / 2
	local relativeX = playerPos.X - floor.Position.X
	local relativeZ = playerPos.Z - floor.Position.Z
	return math.abs(relativeX) < halfX and math.abs(relativeZ) < halfZ
end

local function startFloorMechanics(ctx)
	local shortsFloor = ctx.mapRefs.floors and ctx.mapRefs.floors[FLOOR_SHORTS]
	local shortsCenter: Vector3? = ctx.mapRefs.shortsCenter
	local shortsKillRadius: number = ctx.mapRefs.shortsKillRadius or 4

	_state.mechanicsThread = task.spawn(function()
		while _state.active do
			RunService.Heartbeat:Wait()
			if not _state.active then
				return
			end
			for _, player in _state.players do
				local char = player.Character
				if not char then
					continue
				end
				local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
				local hum = char:FindFirstChildOfClass("Humanoid")
				if not hrp or not hum then
					continue
				end

				-- SHORTS blackhole pull. Each frame, blend the player's current
				-- velocity with an inward bias toward the kill core. Distance
				-- falloff makes the pull punishing near the core (gravitational
				-- feel) and gentle out near the floor edges. If they cross the
				-- kill radius, instant death — Tower's CharacterAdded handler
				-- respawns them at the tower spawn so they can retry.
				if shortsCenter and isOverFloor(hrp.Position, shortsFloor) then
					local toCenter = Vector3.new(
						shortsCenter.X - hrp.Position.X,
						0,
						shortsCenter.Z - hrp.Position.Z
					)
					local distance = toCenter.Magnitude
					if distance < shortsKillRadius then
						if hum.Health > 0 then
							hum.Health = 0
						end
					elseif distance > 0.1 then
						local inward = toCenter.Unit
						-- Falloff: 1.0× pull at SHORTS_FALLOFF_REACH studs out,
						-- ramping aggressively up to SHORTS_FALLOFF_PEAK× near
						-- the core. The exponent makes the curve steeper so it
						-- accelerates the closer you get.
						local proximity = math.clamp(1 - distance / SHORTS_FALLOFF_REACH, 0, 1)
						local falloff = 1 + proximity * proximity * (SHORTS_FALLOFF_PEAK - 1)
						local pullX = inward.X * SHORTS_PULL_SPEED * falloff
						local pullZ = inward.Z * SHORTS_PULL_SPEED * falloff
						local v = hrp.AssemblyLinearVelocity
						local newX = v.X * (1 - SHORTS_PULL_BIAS) + pullX * SHORTS_PULL_BIAS
						local newZ = v.Z * (1 - SHORTS_PULL_BIAS) + pullZ * SHORTS_PULL_BIAS
						hrp.AssemblyLinearVelocity = Vector3.new(newX, v.Y, newZ)
					end
				end
			end
		end
	end)
end

-- ── Pad hold + win condition ────────────────────────────────────────────────

local function findPlayerOnPad(pad: Part, player: Player): boolean
	local character = player.Character
	if not character then
		return false
	end
	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return false
	end
	local relative = hrp.Position - pad.Position
	local halfX = pad.Size.X * 0.5 + 1
	local halfZ = pad.Size.Z * 0.5 + 1
	local belowGround = relative.Y < -2
	if belowGround then
		return false
	end
	local onTop = math.abs(relative.X) < halfX and math.abs(relative.Z) < halfZ and relative.Y < 8
	return onTop
end

local function startUpdateLoop(ctx)
	local pad = ctx.mapRefs.capturePad
	_state.updateThread = task.spawn(function()
		local last = os.clock()
		while _state.active do
			RunService.Heartbeat:Wait()
			local now = os.clock()
			local dt = now - last
			last = now

			local maxHold = 0
			local maxPlayer: Player? = nil
			for _, player in _state.players do
				if not player.Parent then
					continue
				end
				local on = findPlayerOnPad(pad, player)
				_state.onPad[player] = on
				if on then
					_state.padHold[player] = (_state.padHold[player] or 0) + dt
				end
				local h = _state.padHold[player] or 0
				if h > maxHold then
					maxHold = h
					maxPlayer = player
				end
			end

			if maxPlayer and maxHold >= GameConfig.TOWER_PAD_HOLD_SECONDS then
				_state.winner = maxPlayer
				_state.active = false
				ctx.endMatch(
					string.format("%s TOUCHED GRASS!", _state.winner.Name),
					_state:_perPlayerScore()
				)
				return
			end

			if os.time() >= _state.endsAt then
				_state.active = false
				_state.winner = maxPlayer
				local headline = maxPlayer and string.format("%s SURVIVED LONGEST", maxPlayer.Name)
					or "TIME UP — NO WINNER"
				ctx.endMatch(headline, _state:_perPlayerScore())
				return
			end

			-- Periodic broadcast (every ~0.4s). Iterate _state.players (not
			-- just _state.padHold) so a player who's earned floor-entry bonus
			-- points but hasn't touched the pad yet still appears, and embed
			-- the TOTAL score (pad-time × 10 + bonus) so the leaderboard
			-- reflects level-up rewards immediately.
			if math.fmod(math.floor(now * 10), 4) == 0 then
				local board = {}
				for _, player in _state.players do
					local padTime = _state.padHold[player] or 0
					local padScore = math.floor(padTime * 10)
					local bonus = _state.bonusScore[player] or 0
					table.insert(board, {
						name = player.Name,
						time = padTime,
						score = padScore + bonus,
					})
				end
				Remotes.event("MatchUpdate"):FireAllClients({
					mapId = Maps.TOWER,
					state = {
						leaderboard = board,
						padHoldTarget = GameConfig.TOWER_PAD_HOLD_SECONDS,
						endsAt = _state.endsAt,
					},
				})
			end
		end
	end)
end

function _state:_perPlayerScore(): { [Player]: number }
	local out: { [Player]: number } = {}
	for _, player in _state.players do
		local padPart = math.floor((_state.padHold[player] or 0) * 10)
		local bonus = _state.bonusScore[player] or 0
		out[player] = padPart + bonus
	end
	return out
end

-- Floor-entry detection. Hooks each non-spawn floor's Touched event and fires
-- a ONE-TIME reward (toast + bonus points) the first time a player reaches
-- that floor. Tracked per-player so falling/dying and climbing back up never
-- re-triggers the reward.
local function bindFloorEntries(ctx)
	local floors = ctx.mapRefs.floors
	if not floors then
		return
	end
	for floorIdx = 2, #floors do
		local floor = floors[floorIdx]
		if not floor then
			continue
		end
		local message = LEVEL_AWARDS[floorIdx]
		if not message then
			continue
		end
		local conn = floor.Touched:Connect(function(part)
			if not _state.active then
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
			local reached = _state.floorsReached[player]
			if not reached then
				reached = {}
				_state.floorsReached[player] = reached
			end
			if reached[floorIdx] then
				return
			end
			reached[floorIdx] = true
			_state.bonusScore[player] = (_state.bonusScore[player] or 0) + LEVEL_REWARD_POINTS
			Remotes.event("TowerLevelUp"):FireClient(player, {
				floorIndex = floorIdx,
				message = message,
				points = LEVEL_REWARD_POINTS,
			})
		end)
		table.insert(_state.connections, conn)
	end
end

-- ── Per-player music zones ──────────────────────────────────────────────────

-- Tower has two music tracks: a doomscrolling loop for the lower floors and a
-- peaceful loop for the GRASS layer at the top. Every non-spawn floor's
-- Touched event is hooked; the first time a player crosses into a different
-- zone the server tells their client to swap. Falling back down (or dying and
-- respawning at the bottom) naturally retriggers via the lower floor's Touched
-- so the music returns to the doomscroll track without extra plumbing.
local function bindMusicZones(ctx)
	local floors = ctx.mapRefs.floors
	if not floors then
		return
	end
	for floorIdx = 1, #floors do
		local floor = floors[floorIdx]
		if not floor then
			continue
		end
		local zone = (floorIdx == FLOOR_GRASS) and "grass" or "tower"
		local conn = floor.Touched:Connect(function(part)
			if not _state.active then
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
			if _state.musicZone[player] == zone then
				return
			end
			_state.musicZone[player] = zone
			Remotes.event("TowerMusicZone"):FireClient(player, { zone = zone })
		end)
		table.insert(_state.connections, conn)
	end
end

-- ── Death + fall handling ───────────────────────────────────────────────────

-- Build a hidden SpawnLocation at the tower spawn and point every player's
-- RespawnLocation at it. Roblox auto-spawns dying players directly there
-- instead of at the world origin (= the lobby), so the player goes from
-- "dead" → "back at the bottom of the tower" without ever appearing in the
-- lobby. This is the Roblox-native respawn handoff and replaces the older
-- CharacterAdded-and-teleport hack which had a race window where the new
-- character could land at world origin before the teleport ran.
local function buildTowerSpawnLocation(ctx): SpawnLocation
	local existing = ctx.mapRefs.root:FindFirstChild("TowerSpawnLocation")
	if existing and existing:IsA("SpawnLocation") then
		return existing :: SpawnLocation
	end
	local spawnLoc = Instance.new("SpawnLocation")
	spawnLoc.Name = "TowerSpawnLocation"
	spawnLoc.Anchored = true
	spawnLoc.CanCollide = false
	spawnLoc.Transparency = 1
	spawnLoc.CanQuery = false
	spawnLoc.CanTouch = false
	spawnLoc.AllowTeamChangeOnTouch = false
	spawnLoc.Neutral = true
	spawnLoc.Size = Vector3.new(4, 1, 4)
	spawnLoc.CFrame = ctx.mapRefs.spawnCFrame
	spawnLoc.Enabled = true
	spawnLoc.Parent = ctx.mapRefs.root
	return spawnLoc
end

local function bindPlayerRespawn(ctx, player: Player, spawnLoc: SpawnLocation)
	-- Anchor the player's respawn at the tower SpawnLocation. Roblox now
	-- handles the teleport itself — no CharacterAdded handler needed.
	player.RespawnLocation = spawnLoc

	-- Belt-and-suspenders: on death, also explicitly LoadCharacter after the
	-- short respawn delay, in case the engine drops the auto-respawn for any
	-- reason. Each new character also gets re-bound on CharacterAdded so the
	-- chain is unbroken across multiple deaths.
	local function bindHumanoidDied(character)
		local hum = character:FindFirstChildOfClass("Humanoid")
		if not hum then
			return
		end
		local conn
		conn = hum.Died:Connect(function()
			conn:Disconnect()
			if not _state.active then
				return
			end
			task.wait(Players.RespawnTime + 0.2)
			if _state.active and table.find(_state.players, player) and not player.Character then
				player:LoadCharacter()
			end
		end)
		table.insert(_state.connections, conn)
	end

	local addConn = player.CharacterAdded:Connect(function(character)
		ctx.combat:setEligible(player, true)
		bindHumanoidDied(character)
	end)
	table.insert(_state.connections, addConn)

	if player.Character then
		bindHumanoidDied(player.Character)
	end
end

local function wireFallCatcher(ctx)
	local catcher = ctx.mapRefs.fallCatcher
	local spawnCF = ctx.mapRefs.spawnCFrame
	local conn = catcher.Touched:Connect(function(part)
		local model = part:FindFirstAncestorOfClass("Model")
		if not model then
			return
		end
		local player = Players:GetPlayerFromCharacter(model)
		if not player or not table.find(_state.players, player) then
			return
		end
		local hrp = model:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hrp then
			-- Just teleport — no chained damage. A small fall penalty was
			-- killing low-HP players and cascading them out of the match.
			hrp.CFrame = spawnCF + Vector3.new(0, 4, 0)
		end
	end)
	table.insert(_state.connections, conn)
end

-- ── Public ──────────────────────────────────────────────────────────────────

function Tower.currentScores(): { [Player]: number }
	return _state:_perPlayerScore()
end

function Tower.start(players: { Player }, ctx)
	_state.active = true
	_state.padHold = {}
	_state.onPad = {}
	_state.players = players
	_state.startedAt = os.clock()
	_state.endsAt = os.time() + GameConfig.TOWER_MATCH_SECONDS
	_state.ctx = ctx
	_state.winner = nil
	_state.floorsReached = {}
	_state.bonusScore = {}
	_state.engagedBanner = {}
	_state.savedWalkSpeed = {}
	_state.savedJumpPower = {}
	_state.musicZone = {}

	-- Snappy respawn so dying doesn't lock you out of the climb. Saved value is
	-- restored in stop() so other maps + the lobby pick up their normal cadence.
	_state.savedRespawnTime = Players.RespawnTime
	Players.RespawnTime = 1.5

	-- Roblox-native respawn: every dying player lands at this hidden
	-- SpawnLocation rather than at world origin (= the lobby).
	_state.spawnLocation = buildTowerSpawnLocation(ctx)

	for _, player in players do
		ctx.combat:setEligible(player, true)
		ctx.combat:setTeam(player, nil) -- FFA
		bindPlayerRespawn(ctx, player, _state.spawnLocation)
	end

	wireFallCatcher(ctx)
	bindFloorEntries(ctx)
	bindNotificationBanners(ctx)
	bindMusicZones(ctx)
	startHazardLoop(ctx)
	startFloorMechanics(ctx)
	startUpdateLoop(ctx)
end

function Tower.stop()
	_state.active = false
	disconnectAll()

	-- Release anyone still frozen by a NOTIFICATIONS banner so they don't end
	-- the match stuck at WalkSpeed = 0.
	for player, _ in _state.engagedBanner do
		releasePlayerFromBanner(player, false)
	end

	if _state.savedRespawnTime then
		Players.RespawnTime = _state.savedRespawnTime
		_state.savedRespawnTime = nil
	end

	-- Detach every player's RespawnLocation so they go back to the world
	-- default (= hub origin) once the tower match ends, then nuke the
	-- SpawnLocation Part itself.
	for _, player in _state.players do
		if player.Parent then
			player.RespawnLocation = nil
		end
	end
	if _state.spawnLocation and _state.spawnLocation.Parent then
		_state.spawnLocation:Destroy()
	end
	_state.spawnLocation = nil

	_state.padHold = {}
	_state.onPad = {}
	_state.players = {}
	_state.winner = nil
	_state.floorsReached = {}
	_state.bonusScore = {}
	_state.engagedBanner = {}
	_state.savedWalkSpeed = {}
	_state.savedJumpPower = {}
	_state.musicZone = {}
end

return Tower
