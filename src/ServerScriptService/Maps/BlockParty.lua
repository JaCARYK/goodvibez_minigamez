--!strict
-- Block Party — escort the FRIEND home, navigate bullies, build community.
--
-- Phase flow
--   SETUP   — spawn FRIEND at start, bullies in cluster ambushes along the
--             route, bystanders along the sidewalks watching, cheering crowd
--             pre-staged at the finish.
--   INTRO   — FRIEND speaks ("help me get home?"), waits for [Y] / [1]
--   WALK    — FRIEND auto-walks; bullies in AGGRO_RANGE chase. Players keep
--             FRIEND's confidence up by staying near and using [E] REASSURE.
--             Players can [F] WAVE OVER bystanders for an encounter hint.
--   ENCOUNTER — bullies converge, prompt fires. Combo grows as more bullies
--               arrive. Per-ambush timer shortens as the route progresses.
--   RESOLVE — right answer = topple all bullies in the encounter + combo
--             points. Wrong answer = scaled FRIEND damage + confidence hit.
--   WIN     — FRIEND reaches the finish; cheering crowd jumps for joy.
--   LOSE    — FRIEND health hits 0 (bully damage or low-confidence DOT).
--
-- The point isn't to "defeat" bullies. It's to keep FRIEND okay long enough
-- to make it home — through presence (proximity), reassurance, and rallying
-- the community (bystanders).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local PromptConfig = require(Shared:WaitForChild("Config"):WaitForChild("PromptConfig"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local CharacterFactory = require(script.Parent:WaitForChild("CharacterFactory"))

local BlockParty = {
	matchSeconds = 360,
}

-- ============================================================================
-- TUNABLES
-- ============================================================================

local AGGRO_RANGE = 80
local COMBO_AGGRO_RANGE = 140
local BLOCKING_RANGE = 5.5
local BULLY_SPEED = 8.5
local COMBO_BULLY_SPEED = 13
local INTRO_TIMEOUT = 5
local POST_RESOLVE_PAUSE = 1.6
local FRIEND_PUSHBACK_DISTANCE = 4
local DEFAULT_ENCOUNTER_TIMEOUT = 10

-- Combo scoring
local COMBO_BASE_PER_BULLY = 50
local COMBO_STEP_PER_EXTRA = 50

-- Confidence + presence
local PROXIMITY_RADIUS = 14 -- "near FRIEND" radius for confidence + reassure
local CONFIDENCE_DRAIN_RATE = 5 -- per sec when nobody's near (10s alone ≈ half the bar)
local CONFIDENCE_REGEN_RATE = 4 -- per sec when at least one player is near
local LOW_CONFIDENCE_THRESHOLD = 25
local LOW_CONFIDENCE_DOT = 3 -- HP/sec while below threshold
local WRONG_ANSWER_CONFIDENCE_HIT = 25 -- per bully in the encounter

-- Passive points trickle (rewards keeping FRIEND comfortable between fights)
local TRICKLE_FLOOR = 25 -- no points below this confidence
local TRICKLE_RATE_AT_HALF = 1.0 -- pts/sec at 50% confidence
local TRICKLE_RATE_AT_FULL = 2.0 -- pts/sec at 100% confidence

-- Reassure verb
local REASSURE_COOLDOWN = 8
local REASSURE_HEAL = 6
local REASSURE_CONFIDENCE = 18
local REASSURE_POINTS = 30

-- Bystander wave (multiple allowed; each eliminates one option from the prompt)
local BYSTANDER_WAVE_RADIUS = 9
local BYSTANDER_FOLLOW_SPEED = 11
local BYSTANDER_MAX_ACTIVE = 3 -- at most this many alive on screen simultaneously
local BYSTANDER_MAX_PER_MATCH = 5 -- hard cap across the whole run

-- Fan affirmations only fire when FRIEND is closing in on the finish, so the
-- crowd doesn't yell from across the entire street the whole match.
local FAN_SHOUT_RANGE = 220

-- Per-ambush difficulty schedule. Tuples of (route fraction, bully count,
-- encounter timer in seconds, bully speed multiplier). Final entry is the
-- HEAD BULLY swarm at the doorstep of grass.
local AMBUSHES = {
	{ frac = 0.18, size = 2, timer = 13, speedMul = 1.0 },
	{ frac = 0.32, size = 2, timer = 12, speedMul = 1.0 },
	{ frac = 0.46, size = 3, timer = 10, speedMul = 1.05 },
	{ frac = 0.6, size = 3, timer = 9, speedMul = 1.1 },
	{ frac = 0.72, size = 4, timer = 8, speedMul = 1.18 },
	{ frac = 0.83, size = 4, timer = 7, speedMul = 1.25 },
	{ frac = 0.92, size = 5, timer = 6, speedMul = 1.35 },
}

local SIDEWALK_Z_OFFSET = 20

local _state: any = nil

-- ============================================================================
-- STATE
-- ============================================================================

local function defaultState()
	return {
		active = false,
		ctx = nil :: any,
		players = {} :: { Player },
		friend = nil :: Model?,
		friendConfidence = 100,
		friendMaxConfidence = 100,
		bullies = {} :: { Model },
		bulliesCleared = 0,
		bystanders = {} :: { Model },
		bystanderState = {} :: {
			[Model]: { followingPlayer: Player?, used: boolean, hintUsed: boolean },
		},
		bystandersInvited = 0,
		cheerCrowd = {} :: { Model },
		-- Each player's individual score breakdown so the leaderboard ranks
		-- them competitively. Combo points come from voting correctly on an
		-- encounter; bonus comes from reassure + per-player passive trickle
		-- (only awarded when YOU were near FRIEND during the tick).
		playerScores = {} :: { [Player]: { combo: number, bonus: number, bestCombo: number } },
		waypointIdx = 1,
		introResolved = false,
		matchEnded = false,
		phase = "Setup",
		pendingEncounter = nil :: any,
		promptCounter = 0,
		ambushIdx = 0,
		lastReassureAt = {} :: { [Player]: number },
		updateThread = nil :: thread?,
		connections = {} :: { RBXScriptConnection },
	}
end

local function ensurePlayerScore(player: Player)
	if not _state.playerScores[player] then
		_state.playerScores[player] = { combo = 0, bonus = 0, bestCombo = 0 }
	end
	return _state.playerScores[player]
end

local function playerTotalScore(state, player: Player): number
	local entry = state.playerScores and state.playerScores[player]
	if not entry then
		return 0
	end
	return (state.waypointIdx - 1) * 100 + entry.combo + math.floor(entry.bonus)
end

local function disconnectAll()
	for _, c in _state.connections do
		pcall(function()
			c:Disconnect()
		end)
	end
	_state.connections = {}
end

local function perPlayerScore(state): { [Player]: number }
	local out: { [Player]: number } = {}
	for _, player in state.players do
		out[player] = playerTotalScore(state, player)
	end
	return out
end

local function combo(count: number): number
	if count <= 0 then
		return 0
	end
	return COMBO_BASE_PER_BULLY * count + COMBO_STEP_PER_EXTRA * count * (count - 1) / 2
end

local function pivotTo(model: Model, cf: CFrame)
	if model.PrimaryPart then
		model:PivotTo(cf)
	end
end

-- ============================================================================
-- SPAWN
-- ============================================================================

local function ambushOffsets(size: number): { Vector3 }
	if size <= 2 then
		return {
			Vector3.new(0, 0, SIDEWALK_Z_OFFSET),
			Vector3.new(0, 0, -SIDEWALK_Z_OFFSET),
		}
	elseif size == 3 then
		return {
			Vector3.new(0, 0, SIDEWALK_Z_OFFSET),
			Vector3.new(0, 0, -SIDEWALK_Z_OFFSET),
			Vector3.new(-7, 0, SIDEWALK_Z_OFFSET),
		}
	elseif size == 4 then
		return {
			Vector3.new(2, 0, SIDEWALK_Z_OFFSET),
			Vector3.new(2, 0, -SIDEWALK_Z_OFFSET),
			Vector3.new(-9, 0, SIDEWALK_Z_OFFSET),
			Vector3.new(-9, 0, -SIDEWALK_Z_OFFSET),
		}
	end
	-- size 5: HEAD BULLY in the middle of the road plus four flankers.
	return {
		Vector3.new(-2, 0, 0),
		Vector3.new(4, 0, SIDEWALK_Z_OFFSET),
		Vector3.new(4, 0, -SIDEWALK_Z_OFFSET),
		Vector3.new(-12, 0, SIDEWALK_Z_OFFSET),
		Vector3.new(-12, 0, -SIDEWALK_Z_OFFSET),
	}
end

local function spawnBullies(ctx)
	local waypoints = ctx.mapRefs.waypoints
	local n = #waypoints
	if n < 4 then
		return
	end
	local sidewalkTopY = ctx.mapRefs.sidewalkTopY
	local roadTopY = ctx.mapRefs.roadTopY

	for i, ambush in AMBUSHES do
		local idx = math.max(2, math.min(n - 1, math.floor(ambush.frac * n + 0.5)))
		local wp = waypoints[idx]
		for _, offset in ambushOffsets(ambush.size) do
			-- Center spawn (z=0) lives on the road; flankers on the sidewalks.
			local groundY = (offset.Z == 0) and roadTopY or sidewalkTopY
			local foot = Vector3.new(wp.X + offset.X, groundY, wp.Z + offset.Z)
			local isHead = (offset.Z == 0 and ambush.size == 5)
			local maxHp = isHead and 220 or 100
			local bully = CharacterFactory.buildBully(ctx.mapRefs.root, foot, maxHp)
			bully:SetAttribute("WaypointIdx", idx)
			bully:SetAttribute("AmbushIdx", i)
			bully:SetAttribute("InEncounter", false)
			bully:SetAttribute("SpeedMul", ambush.speedMul)
			if isHead then
				bully:SetAttribute("HeadBully", true)
				bully.Name = "HEAD BULLY"
			end
			table.insert(_state.bullies, bully)
		end
	end
end

local function spawnBystanders(ctx)
	local spots = ctx.mapRefs.bystanderSpawns or {}
	for _, foot in spots do
		local b = CharacterFactory.buildBystander(ctx.mapRefs.root, foot, "BYSTANDER")
		b:SetAttribute("Available", true)
		-- Face the road centerline.
		if b.PrimaryPart then
			local pos = b.PrimaryPart.Position
			local lookAt = Vector3.new(pos.X, pos.Y, 0)
			if math.abs(pos.Z) > 0.5 then
				b:PivotTo(CFrame.lookAt(pos, lookAt))
			end
		end
		_state.bystanderState[b] = { followingPlayer = nil, used = false, hintUsed = false }
		table.insert(_state.bystanders, b)
	end
end

local function spawnFinishCrowd(ctx)
	local spots = ctx.mapRefs.finishCheerSpots or {}
	local center = ctx.mapRefs.finishPart.Position
	for _, foot in spots do
		local fan = CharacterFactory.buildBystander(ctx.mapRefs.root, foot, "FAN")
		fan:SetAttribute("CheerPhase", math.random() * math.pi * 2)
		-- Stagger initial shouts so the crowd doesn't all yell at once.
		fan:SetAttribute("NextShoutAt", os.clock() + math.random(0, 80) / 10)
		if fan.PrimaryPart then
			local pos = fan.PrimaryPart.Position
			local lookAt = Vector3.new(center.X, pos.Y, center.Z)
			local sep = (Vector3.new(pos.X, 0, pos.Z) - Vector3.new(center.X, 0, center.Z)).Magnitude
			if sep > 1 then
				fan:PivotTo(CFrame.lookAt(pos, lookAt))
			end
			fan:SetAttribute("BasePivotY", fan.PrimaryPart.Position.Y)
		end
		table.insert(_state.cheerCrowd, fan)
	end
end

local function removeBullyEntry(bully: Model)
	for i = #_state.bullies, 1, -1 do
		if _state.bullies[i] == bully then
			table.remove(_state.bullies, i)
			break
		end
	end
end

-- ============================================================================
-- BULLY CHASE TICK
-- ============================================================================

local function tickBully(bully: Model, dt: number)
	if
		not bully
		or not bully.Parent
		or not bully.PrimaryPart
		or not _state.friend
		or not _state.friend.PrimaryPart
	then
		return
	end
	local hum = bully:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return
	end
	if bully:GetAttribute("InEncounter") then
		return
	end

	local fpos = _state.friend.PrimaryPart.Position
	local bpos = bully.PrimaryPart.Position

	local enc = _state.pendingEncounter
	local inFight = enc and not enc.isIntro and not enc.resolved
	local speedMul = bully:GetAttribute("SpeedMul") or 1
	local aggroRange = inFight and COMBO_AGGRO_RANGE or AGGRO_RANGE
	local speed = (inFight and COMBO_BULLY_SPEED or BULLY_SPEED) * speedMul

	local flat = Vector3.new(fpos.X - bpos.X, 0, fpos.Z - bpos.Z)
	local distance = flat.Magnitude

	if distance > aggroRange then
		return
	end
	if distance <= BLOCKING_RANGE then
		local facing = flat.Magnitude > 0.001 and flat.Unit or Vector3.new(0, 0, 1)
		pivotTo(bully, CFrame.lookAt(bpos, bpos + facing))
		return
	end

	local dir = flat.Unit
	local move = math.min(distance - BLOCKING_RANGE, speed * dt)
	local newY = bpos.Y + (fpos.Y - bpos.Y) * math.min(1, dt * 4)
	local newPos = Vector3.new(bpos.X + dir.X * move, newY, bpos.Z + dir.Z * move)
	pivotTo(bully, CFrame.lookAt(newPos, newPos + dir))
end

-- ============================================================================
-- BYSTANDER FOLLOW + HINT
-- ============================================================================

local function tickBystander(bystander: Model, dt: number)
	if not bystander or not bystander.Parent or not bystander.PrimaryPart then
		return
	end
	local entry = _state.bystanderState[bystander]
	if not entry or not entry.followingPlayer then
		return
	end
	if not _state.friend or not _state.friend.PrimaryPart then
		return
	end
	-- A waved bystander walks toward FRIEND and stops a few studs out, ready
	-- to speak up at the next encounter.
	local fpos = _state.friend.PrimaryPart.Position
	local bpos = bystander.PrimaryPart.Position
	local target = fpos + Vector3.new(-2, 0, 5) -- slightly behind/beside FRIEND
	local toTarget = Vector3.new(target.X - bpos.X, 0, target.Z - bpos.Z)
	local distance = toTarget.Magnitude
	if distance < 1.5 then
		return
	end
	local dir = toTarget.Unit
	local move = math.min(distance - 1, BYSTANDER_FOLLOW_SPEED * dt)
	local newY = bpos.Y + (target.Y - bpos.Y) * math.min(1, dt * 3)
	local newPos = Vector3.new(bpos.X + dir.X * move, newY, bpos.Z + dir.Z * move)
	pivotTo(bystander, CFrame.lookAt(newPos, newPos + dir))
end

local function pickNextElimination(options, alreadyEliminated): number?
	-- Pick a single index to eliminate this turn. Wrong options first; if
	-- they're all gone, eliminate a good one but ALWAYS leave at least 1 good.
	local correctRemaining, wrongRemaining = {}, {}
	for i, opt in options do
		if not alreadyEliminated[i] then
			if opt.good then
				table.insert(correctRemaining, i)
			else
				table.insert(wrongRemaining, i)
			end
		end
	end
	if #wrongRemaining > 0 then
		return wrongRemaining[math.random(1, #wrongRemaining)]
	end
	if #correctRemaining > 1 then
		return correctRemaining[math.random(1, #correctRemaining)]
	end
	return nil -- only 1 good left, can't eliminate without giving away the answer
end

local function showFloatingBubble(
	model: Model,
	name: string,
	text: string,
	fillColor: Color3,
	textColor: Color3,
	lifetime: number,
	sizePx: Vector2?
)
	local head = model:FindFirstChild("Head") :: BasePart?
	if not head then
		return
	end
	local existing = head:FindFirstChild(name)
	if existing then
		existing:Destroy()
	end
	-- Default bubble: 180×55 (smaller than before so it doesn't crowd the
	-- nameplate / HP bar that lives just above the same head). World offset
	-- 4 studs — sits just above the nameplate (which is at +3.2 studs) so the
	-- bubble stays in the player's natural eyeline instead of floating off
	-- the top of the screen during close-up reassure interactions.
	local size = sizePx or Vector2.new(180, 55)
	local bg = Instance.new("BillboardGui")
	bg.Name = name
	bg.Adornee = head
	bg.Size = UDim2.new(0, size.X, 0, size.Y)
	bg.StudsOffsetWorldSpace = Vector3.new(0, 4, 0)
	bg.AlwaysOnTop = true
	bg.MaxDistance = 650
	bg.Parent = head

	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundColor3 = fillColor
	frame.BorderSizePixel = 0
	frame.Parent = bg
	local fc = Instance.new("UICorner")
	fc.CornerRadius = UDim.new(0, 10)
	fc.Parent = frame
	local fs = Instance.new("UIStroke")
	fs.Color = Color3.fromRGB(40, 30, 60)
	fs.Thickness = 2
	fs.Parent = frame

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(0.92, 0.92)
	label.Position = UDim2.fromScale(0.04, 0.04)
	label.Text = text
	label.TextColor3 = textColor
	label.TextScaled = true
	label.TextWrapped = true
	label.Font = Enum.Font.GothamBold
	label.Parent = frame

	if lifetime > 0 then
		task.delay(lifetime, function()
			if bg.Parent then
				bg:Destroy()
			end
		end)
	end
end

local function fireSingleHint(bystander: Model, encId: string)
	local enc = _state.pendingEncounter
	if not enc or enc.isIntro or enc.resolved or enc.id ~= encId then
		return
	end
	local entry = _state.bystanderState[bystander]
	if not entry or entry.hintUsed or not bystander.Parent then
		return
	end

	enc.eliminatedIndices = enc.eliminatedIndices or {}
	local idx = pickNextElimination(enc.options or {}, enc.eliminatedIndices)
	if not idx then
		return
	end
	enc.eliminatedIndices[idx] = true
	enc.hintCount = (enc.hintCount or 0) + 1
	entry.hintUsed = true

	showFloatingBubble(
		bystander,
		"HintBubble",
		string.format("Definitely not #%d!", idx),
		Color3.fromRGB(255, 245, 220),
		Color3.fromRGB(40, 30, 60),
		POST_RESOLVE_PAUSE + 4
	)
	Remotes.event("PromptHint"):FireAllClients({
		id = enc.id,
		eliminatedIndex = idx,
		bystanderCount = enc.hintCount,
	})
	-- Despawn this bystander after the encounter wraps up. The total-invited
	-- counter still counts them — they used their turn.
	task.delay(POST_RESOLVE_PAUSE + 4, function()
		if bystander and bystander.Parent then
			bystander:Destroy()
		end
		if _state and _state.bystanderState then
			_state.bystanderState[bystander] = nil
		end
	end)
end

-- Fires hints for all currently-waved bystanders that haven't fired yet.
-- Staggers by 0.45s each so options gray out one-at-a-time, not all at once.
local function tryFireAllHints()
	local enc = _state.pendingEncounter
	if not enc or enc.isIntro or enc.resolved then
		return
	end
	local encId = enc.id
	local pending = {}
	for bystander, entry in _state.bystanderState do
		if entry.followingPlayer and not entry.hintUsed and bystander.Parent then
			table.insert(pending, bystander)
		end
	end
	for i, bystander in pending do
		local delay = (i - 1) * 0.45
		task.delay(delay, function()
			if not _state or not _state.active then
				return
			end
			fireSingleHint(bystander, encId)
		end)
	end
end

local function handleWave(player: Player)
	-- Cumulative cap: only N bystanders can ever be invited per match.
	if _state.bystandersInvited >= BYSTANDER_MAX_PER_MATCH then
		return
	end
	-- Concurrent cap: at most M bystanders alive on screen at once.
	local activeCount = 0
	for bystander, entry in _state.bystanderState do
		if entry.followingPlayer and bystander.Parent then
			activeCount += 1
		end
	end
	if activeCount >= BYSTANDER_MAX_ACTIVE then
		return
	end

	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end
	local nearest, nearestDist = nil :: Model?, math.huge
	for bystander, entry in _state.bystanderState do
		if
			entry.followingPlayer
			or entry.used
			or not bystander.Parent
			or not bystander.PrimaryPart
		then
			continue
		end
		local d = (bystander.PrimaryPart.Position - hrp.Position).Magnitude
		if d <= BYSTANDER_WAVE_RADIUS and d < nearestDist then
			nearest = bystander
			nearestDist = d
		end
	end
	if not nearest then
		return
	end
	local entry = _state.bystanderState[nearest]
	entry.followingPlayer = player
	entry.used = true
	nearest:SetAttribute("Available", false)
	_state.bystandersInvited += 1

	showFloatingBubble(
		nearest,
		"HintBubble",
		"On my way!",
		Color3.fromRGB(255, 245, 220),
		Color3.fromRGB(40, 30, 60),
		2
	)
	-- If a prompt is already up, let this bystander's hint fire too.
	tryFireAllHints()
end

-- ============================================================================
-- REASSURE
-- ============================================================================

local PLAYER_REASSURE_LINES = {
	"YOU GOT THIS!",
	"DON'T LET 'EM WIN",
	"YOU'RE NOT ALONE",
	"WE'RE WITH YOU",
	"BREATHE — YOU'RE OKAY",
	"THEY DON'T DEFINE YOU",
	"I'M PROUD OF YOU",
	"ALMOST THERE",
}

local THANK_YOU_LINES = {
	"THANK YOU",
	"THAT MEANS A LOT",
	"I NEEDED THAT",
	"YOU'RE THE BEST",
	"OKAY... OKAY",
	"I CAN DO THIS",
	"I'M LUCKY TO HAVE YOU",
}

local FAN_LINES = {
	"GO FRIEND GO!",
	"YOU GOT THIS!",
	"ALMOST THERE!",
	"YEAHHH!",
	"WE BELIEVE IN YOU!",
	"FINISH STRONG!",
	"WE'RE PROUD OF YOU!",
	"JUST A LITTLE FURTHER!",
	"DON'T STOP!",
	"WOOOO!",
}

local function showPlayerReassure(player: Player, line: string)
	local char = player.Character
	if not char then
		return
	end
	showFloatingBubble(
		char,
		"ReassureBubble",
		line,
		Color3.fromRGB(220, 230, 255),
		Color3.fromRGB(40, 60, 120),
		5.0
	)
end

local function showThankYou(line: string)
	if not _state.friend then
		return
	end
	showFloatingBubble(
		_state.friend,
		"ThankYouBubble",
		line,
		Color3.fromRGB(255, 200, 230),
		Color3.fromRGB(120, 50, 100),
		5.5
	)
end

local function handleReassure(player: Player)
	if not _state.friend or not _state.friend.PrimaryPart then
		return
	end
	if _state.phase ~= "Walk" and _state.phase ~= "Encounter" then
		return
	end
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end
	if (hrp.Position - _state.friend.PrimaryPart.Position).Magnitude > PROXIMITY_RADIUS then
		return
	end
	local now = os.clock()
	local last = _state.lastReassureAt[player] or 0
	if now - last < REASSURE_COOLDOWN then
		return
	end
	_state.lastReassureAt[player] = now

	local hum = _state.friend:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health > 0 then
		hum.Health = math.min(hum.MaxHealth, hum.Health + REASSURE_HEAL)
	end
	_state.friendConfidence =
		math.clamp(_state.friendConfidence + REASSURE_CONFIDENCE, 0, _state.friendMaxConfidence)
	-- Reassure points go to the player who pressed E — that's their personal
	-- contribution to the leaderboard.
	ensurePlayerScore(player).bonus += REASSURE_POINTS

	-- Player says something nice. Half a second later FRIEND responds — you
	-- can see the line landing instead of both bubbles popping at once.
	local playerLine = PLAYER_REASSURE_LINES[math.random(1, #PLAYER_REASSURE_LINES)]
	local friendLine = THANK_YOU_LINES[math.random(1, #THANK_YOU_LINES)]
	showPlayerReassure(player, playerLine)
	task.delay(0.7, function()
		if _state and _state.active then
			showThankYou(friendLine)
		end
	end)

	Remotes.event("ReassureFx"):FireAllClients({
		playerName = player.Name,
		points = REASSURE_POINTS,
	})
end

-- ============================================================================
-- CONFIDENCE + PASSIVE SCORE TICKS
-- ============================================================================

local function tickConfidence(dt: number)
	if not _state.friend or not _state.friend.PrimaryPart then
		return
	end
	-- Confidence drain + anxiety DOT only run during the Walk phase. During
	-- an encounter the player is locked into a prompt and physically can't
	-- close on FRIEND — punishing them for distance there has no agency
	-- attached. Setup/Intro/post-resolve hold also pause the system.
	if _state.phase ~= "Walk" then
		return
	end
	local fpos = _state.friend.PrimaryPart.Position
	local hasNearbyPlayer = false
	for _, player in _state.players do
		local char = player.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hrp and (hrp.Position - fpos).Magnitude <= PROXIMITY_RADIUS then
			hasNearbyPlayer = true
			break
		end
	end

	if hasNearbyPlayer then
		_state.friendConfidence = math.clamp(
			_state.friendConfidence + CONFIDENCE_REGEN_RATE * dt,
			0,
			_state.friendMaxConfidence
		)
	else
		_state.friendConfidence = math.max(0, _state.friendConfidence - CONFIDENCE_DRAIN_RATE * dt)
	end

	if _state.friendConfidence < LOW_CONFIDENCE_THRESHOLD then
		local hum = _state.friend:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 then
			hum:TakeDamage(LOW_CONFIDENCE_DOT * dt)
		end
	end
end

local function tickPassiveScore(dt: number)
	-- Passive trickle gates on Walk for the same reason as confidence — the
	-- player has agency over their proximity only between encounters.
	if _state.phase ~= "Walk" then
		return
	end
	local conf = _state.friendConfidence
	if conf <= TRICKLE_FLOOR then
		return
	end
	-- Piecewise: floor→half ramps to RATE_AT_HALF, half→full ramps to RATE_AT_FULL.
	local rate
	if conf <= 50 then
		local t = (conf - TRICKLE_FLOOR) / (50 - TRICKLE_FLOOR)
		rate = TRICKLE_RATE_AT_HALF * t
	else
		local t = (conf - 50) / 50
		rate = TRICKLE_RATE_AT_HALF + (TRICKLE_RATE_AT_FULL - TRICKLE_RATE_AT_HALF) * t
	end
	-- Only players within the proximity radius of FRIEND get the trickle —
	-- being near her is the act being rewarded, not just being in the match.
	if not _state.friend or not _state.friend.PrimaryPart then
		return
	end
	local fpos = _state.friend.PrimaryPart.Position
	for _, player in _state.players do
		local char = player.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hrp and (hrp.Position - fpos).Magnitude <= PROXIMITY_RADIUS then
			ensurePlayerScore(player).bonus += rate * dt
		end
	end
end

local function tickFinishCrowd()
	local now = os.clock()
	-- Gate the affirmation shouts: only fire when FRIEND is closing in on the
	-- finish, so the crowd isn't yelling from across town for the entire match.
	local shoutsEnabled = false
	if _state.friend and _state.friend.PrimaryPart then
		local fpos = _state.friend.PrimaryPart.Position
		local finishPos = _state.ctx.mapRefs.finishPart.Position
		shoutsEnabled = (fpos - finishPos).Magnitude <= FAN_SHOUT_RANGE
	end

	for _, fan in _state.cheerCrowd do
		if not fan or not fan.Parent or not fan.PrimaryPart then
			continue
		end
		local phase = fan:GetAttribute("CheerPhase") or 0
		local basePivotY = fan:GetAttribute("BasePivotY")
		if not basePivotY then
			basePivotY = fan.PrimaryPart.Position.Y
			fan:SetAttribute("BasePivotY", basePivotY)
		end
		-- Half-rectified sine = jump-and-land (only the up swing, no underground).
		local hop = math.max(0, math.sin(now * 6 + phase)) * 1.4
		local cf = fan.PrimaryPart.CFrame
		local pos = cf.Position
		local rotOnly = cf - cf.Position
		pivotTo(fan, CFrame.new(pos.X, basePivotY + hop, pos.Z) * rotOnly)

		if shoutsEnabled then
			local nextShoutAt = fan:GetAttribute("NextShoutAt") or 0
			if now >= nextShoutAt then
				showFloatingBubble(
					fan,
					"ShoutBubble",
					FAN_LINES[math.random(1, #FAN_LINES)],
					Color3.fromRGB(255, 240, 140),
					Color3.fromRGB(40, 30, 60),
					2.2,
					Vector2.new(160, 52) -- smaller than the default 220×70 reassure/hint bubbles
				)
				fan:SetAttribute("NextShoutAt", now + math.random(40, 80) / 10) -- 4–8s
			end
		else
			-- Out of range: keep pushing the next-shout time forward so we don't
			-- discharge a backlog the moment the player crosses into range.
			fan:SetAttribute("NextShoutAt", now + math.random(0, 30) / 10)
		end
	end
end

-- ============================================================================
-- ANIMATIONS
-- ============================================================================

local function topple(model: Model)
	if not model or not model.PrimaryPart then
		return
	end
	local cf = model.PrimaryPart.CFrame
	local fellCF = cf * CFrame.Angles(0, 0, math.rad(-90)) - cf.UpVector * 1.5

	local progress = Instance.new("NumberValue")
	progress.Value = 0
	progress.Parent = model

	local tween = TweenService:Create(
		progress,
		TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.In),
		{ Value = 1 }
	)
	local conn = progress.Changed:Connect(function(v)
		if not model.PrimaryPart then
			return
		end
		pivotTo(model, cf:Lerp(fellCF, v))
	end)
	tween:Play()
	tween.Completed:Connect(function()
		conn:Disconnect()
		progress:Destroy()
	end)
end

local function pushFriendBack()
	if not _state.friend or not _state.friend.PrimaryPart then
		return
	end
	local cf = _state.friend.PrimaryPart.CFrame
	local backCF = cf - cf.LookVector * FRIEND_PUSHBACK_DISTANCE
	local stumbleCF = backCF * CFrame.Angles(math.rad(-15), 0, 0)

	local progress = Instance.new("NumberValue")
	progress.Value = 0
	progress.Parent = _state.friend

	local outTween =
		TweenService:Create(progress, TweenInfo.new(0.3, Enum.EasingStyle.Quad), { Value = 1 })
	local conn = progress.Changed:Connect(function(v)
		if not _state.friend or not _state.friend.PrimaryPart then
			return
		end
		pivotTo(_state.friend, cf:Lerp(stumbleCF, v))
	end)
	outTween:Play()
	outTween.Completed:Connect(function()
		conn:Disconnect()
		task.wait(0.3)
		if not _state.friend or not _state.friend.PrimaryPart then
			progress:Destroy()
			return
		end
		local landingCF = _state.friend.PrimaryPart.CFrame
		pivotTo(
			_state.friend,
			CFrame.lookAt(landingCF.Position, landingCF.Position + cf.LookVector)
		)
		progress:Destroy()
	end)
end

-- ============================================================================
-- INTRO
-- ============================================================================

local function fireIntro()
	_state.promptCounter += 1
	local introId = "intro_" .. tostring(_state.promptCounter)
	_state.pendingEncounter = {
		id = introId,
		isIntro = true,
		bullies = {} :: { Model },
		startedAt = os.time(),
		endsAt = os.time() + INTRO_TIMEOUT,
		resolved = false,
	}
	Remotes.event("PromptShow"):FireAllClients({
		id = introId,
		intro = true,
		question = "Hey! I just need to get back home, but bullies are blocking the way. Can you help me get there?",
		speaker = "FRIEND",
		options = {
			{ text = "YES, LET'S GO", good = true },
		},
		startedAt = _state.pendingEncounter.startedAt,
		endsAt = _state.pendingEncounter.endsAt,
		comboCount = 0,
	})
end

local function resolveIntro()
	if not _state.pendingEncounter or not _state.pendingEncounter.isIntro then
		return
	end
	if _state.pendingEncounter.resolved then
		return
	end
	_state.pendingEncounter.resolved = true
	Remotes.event("PromptResolve"):FireAllClients({
		id = _state.pendingEncounter.id,
		winningIndex = 1,
		wasGood = true,
		intro = true,
		comboCount = 0,
	})
	_state.pendingEncounter = nil
	_state.introResolved = true
	_state.phase = "Walk"
end

-- ============================================================================
-- ENCOUNTERS
-- ============================================================================

local function broadcastComboUpdate()
	if not _state.pendingEncounter or _state.pendingEncounter.isIntro then
		return
	end
	Remotes.event("MatchUpdate"):FireAllClients({
		mapId = Maps.BLOCK_PARTY,
		state = {
			promptComboCount = #_state.pendingEncounter.bullies,
			waypointIdx = _state.waypointIdx,
			waypointTotal = #_state.ctx.mapRefs.waypoints,
		},
	})
end

local function joinEncounter(bully: Model)
	local enc = _state.pendingEncounter
	if not enc or enc.isIntro or enc.resolved then
		return
	end
	if bully:GetAttribute("InEncounter") then
		return
	end
	for _, existing in enc.bullies do
		if existing == bully then
			return
		end
	end
	table.insert(enc.bullies, bully)
	bully:SetAttribute("InEncounter", true)
	broadcastComboUpdate()
end

local function fireEncounter(firstBully: Model)
	if
		not firstBully
		or not firstBully.PrimaryPart
		or not _state.friend
		or not _state.friend.PrimaryPart
	then
		return
	end

	local fpos = _state.friend.PrimaryPart.Position
	local bcf = firstBully.PrimaryPart.CFrame
	pivotTo(firstBully, CFrame.lookAt(bcf.Position, Vector3.new(fpos.X, bcf.Position.Y, fpos.Z)))
	local fcf = _state.friend.PrimaryPart.CFrame
	local bpos = firstBully.PrimaryPart.Position
	pivotTo(_state.friend, CFrame.lookAt(fcf.Position, Vector3.new(bpos.X, fcf.Position.Y, bpos.Z)))

	local choice = PromptConfig.random()
	_state.promptCounter += 1
	local id = "enc_" .. tostring(_state.promptCounter)
	local ambushIdx = firstBully:GetAttribute("AmbushIdx")
	local ambush = ambushIdx and AMBUSHES[ambushIdx]
	local timer = (ambush and ambush.timer) or DEFAULT_ENCOUNTER_TIMEOUT
	_state.ambushIdx = ambushIdx or 0
	_state.pendingEncounter = {
		id = id,
		isIntro = false,
		bullies = { firstBully },
		options = choice.options,
		startedAt = os.time(),
		endsAt = os.time() + timer,
		resolved = false,
		eliminatedIndices = {} :: { [number]: boolean },
		hintCount = 0,
		votes = {} :: { [Player]: number }, -- per-player vote indices
	}
	firstBully:SetAttribute("InEncounter", true)
	_state.phase = "Encounter"

	Remotes.event("PromptShow"):FireAllClients({
		id = id,
		intro = false,
		question = choice.question,
		options = choice.options,
		startedAt = _state.pendingEncounter.startedAt,
		endsAt = _state.pendingEncounter.endsAt,
		comboCount = 1,
	})

	-- All currently-waved bystanders fire their hints as the prompt opens —
	-- staggered so the options gray out one at a time.
	tryFireAllHints()
end

local function resolveEncounter()
	local enc = _state.pendingEncounter
	if not enc or enc.isIntro or enc.resolved then
		return
	end
	enc.resolved = true

	local options = enc.options or {}
	local count = #enc.bullies
	local pointsPerCorrect = combo(count)

	-- Tally each player's vote. Non-voters (timed out) count as wrong.
	local correctCount = 0
	local wrongCount = 0
	local voterOutcomes: { [Player]: { wasGood: boolean, voteIdx: number, points: number } } = {}
	for _, player in _state.players do
		local idx = enc.votes[player]
		local opt = idx and options[idx]
		local wasGood = opt and opt.good == true
		voterOutcomes[player] = {
			wasGood = wasGood,
			voteIdx = idx or 0,
			points = wasGood and pointsPerCorrect or 0,
		}
		if wasGood then
			correctCount += 1
		else
			wrongCount += 1
		end
	end

	-- World outcome: majority correct topples the bullies; otherwise FRIEND
	-- gets pushed. Tie counts as wrong (penalty for indecision).
	local worldGood = correctCount > wrongCount

	-- Award personal scores to correct voters.
	for player, outcome in voterOutcomes do
		if outcome.wasGood then
			local entry = ensurePlayerScore(player)
			entry.combo += outcome.points
			if count > entry.bestCombo then
				entry.bestCombo = count
			end
		end
	end

	-- World damage: still server-authoritative + scaled by wrong proportion.
	-- The bullies-falling vs bullies-lunging animation is now CLIENT-SIDE per
	-- player (each client locally tweens the models based on personal vote);
	-- the server-side topple/pushFriendBack calls are intentionally dropped
	-- so they don't collide with per-player animations.
	if worldGood then
		_state.bulliesCleared += count
	else
		local hum = _state.friend and _state.friend:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 then
			local total = math.max(1, correctCount + wrongCount)
			local damageScale = wrongCount / total
			hum:TakeDamage(GameConfig.BLOCK_PARTY_BAD_ANSWER_DAMAGE * count * damageScale)
		end
		_state.friendConfidence =
			math.max(0, _state.friendConfidence - WRONG_ANSWER_CONFIDENCE_HIT * count)
	end

	-- Bullies despawn from the world after the per-client animations have had
	-- time to play (1.6s POST_RESOLVE_PAUSE leaves room for both topple and
	-- lunge clients to finish).
	local bulliesToClear = {}
	for _, bully in enc.bullies do
		table.insert(bulliesToClear, bully)
	end
	-- Server-side fade-out as a visibility safety net. Per-player client
	-- animations write CFrame locally and don't fight transparency; this
	-- guarantees bullies disappear visually even if a client animation
	-- failed to fire (replication race, dropped event, etc).
	for _, bully in bulliesToClear do
		if not bully or not bully.Parent then
			continue
		end
		for _, descendant in bully:GetDescendants() do
			if descendant:IsA("BasePart") then
				TweenService
					:Create(
						descendant,
						TweenInfo.new(0.6, Enum.EasingStyle.Quad),
						{ Transparency = 1 }
					)
					:Play()
			elseif descendant:IsA("Decal") then
				TweenService
					:Create(
						descendant,
						TweenInfo.new(0.6, Enum.EasingStyle.Quad),
						{ Transparency = 1 }
					)
					:Play()
			elseif descendant:IsA("BillboardGui") then
				descendant.Enabled = false
			end
		end
	end
	task.delay(1.8, function()
		for _, bully in bulliesToClear do
			if bully and bully.Parent then
				bully:Destroy()
			end
		end
	end)

	for _, bully in enc.bullies do
		removeBullyEntry(bully)
	end

	-- Per-player resolve payload: each client gets THEIR own wasGood + points,
	-- plus the live model refs so the client can tween bullies/FRIEND locally
	-- to match this player's personal outcome.
	for _, player in _state.players do
		local outcome = voterOutcomes[player]
		Remotes.event("PromptResolve"):FireClient(player, {
			id = enc.id,
			winningIndex = outcome.voteIdx,
			wasGood = outcome.wasGood,
			comboCount = count,
			pointsAwarded = outcome.points,
			worldGood = worldGood,
			voteSummary = { correct = correctCount, wrong = wrongCount },
			bullies = bulliesToClear,
			friend = _state.friend,
		})
	end

	-- Cleanup is driven by the main loop (see startMainLoop) instead of a
	-- task.delay closure. If anything in the closure environment errored it
	-- could leave the encounter "stuck" (pendingEncounter never cleared,
	-- phase never returned to Walk) — polling makes that impossible.
	enc.cleanupAt = os.clock() + POST_RESOLVE_PAUSE
end

local function maybeResolveOnAllVotes()
	local enc = _state.pendingEncounter
	if not enc or enc.resolved or enc.isIntro then
		return
	end
	local voted = 0
	for _ in enc.votes do
		voted += 1
	end
	if voted >= #_state.players then
		resolveEncounter()
	end
end

-- ============================================================================
-- WALK + ENCOUNTER TRIGGER
-- ============================================================================

local function tickFriend(dt: number)
	if not _state.friend or _state.phase ~= "Walk" then
		return
	end
	if not _state.friend.PrimaryPart then
		return
	end
	local hum = _state.friend:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return
	end

	local waypoints = _state.ctx.mapRefs.waypoints
	local target = waypoints[_state.waypointIdx]
	if not target then
		return
	end

	local hrp = _state.friend.PrimaryPart
	local toTarget = target - hrp.Position
	local flat = Vector3.new(toTarget.X, 0, toTarget.Z)
	local distance = flat.Magnitude
	if distance < 1.0 then
		_state.waypointIdx += 1
		return
	end
	local dir = flat.Unit
	local speed = GameConfig.BLOCK_PARTY_FRIEND_BASE_SPEED
	local move = math.min(distance, speed * dt)
	local newPos =
		Vector3.new(hrp.Position.X + dir.X * move, hrp.Position.Y, hrp.Position.Z + dir.Z * move)
	pivotTo(_state.friend, CFrame.lookAt(newPos, newPos + dir))
end

local function checkEncounterTrigger()
	if not _state.friend or not _state.friend.PrimaryPart then
		return
	end
	local fpos = _state.friend.PrimaryPart.Position
	for _, bully in _state.bullies do
		if not bully.Parent or not bully.PrimaryPart then
			continue
		end
		if bully:GetAttribute("InEncounter") then
			continue
		end
		local bpos = bully.PrimaryPart.Position
		local flat = Vector3.new(fpos.X - bpos.X, 0, fpos.Z - bpos.Z)
		if flat.Magnitude <= BLOCKING_RANGE then
			if not _state.pendingEncounter then
				fireEncounter(bully)
			elseif not _state.pendingEncounter.isIntro and not _state.pendingEncounter.resolved then
				joinEncounter(bully)
			end
		end
	end
end

-- ============================================================================
-- LOOP
-- ============================================================================

local function checkEndConditions(ctx)
	if _state.matchEnded then
		return
	end
	local hum = _state.friend and _state.friend:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		_state.matchEnded = true
		_state.active = false
		ctx.endMatch("FRIEND DIDN'T MAKE IT", perPlayerScore(_state))
		return
	end
	if _state.waypointIdx > #ctx.mapRefs.waypoints then
		_state.matchEnded = true
		_state.active = false
		ctx.endMatch("Great job! Friend safely reached home.", perPlayerScore(_state))
		return
	end
end

local function broadcastUpdate(ctx)
	local hum = _state.friend and _state.friend:FindFirstChildOfClass("Humanoid")
	local hrp = _state.friend and _state.friend.PrimaryPart
	local enc = _state.pendingEncounter

	-- Per-player leaderboard so players can compete on points instead of
	-- everyone sharing one team total.
	local leaderboard = {}
	for _, player in _state.players do
		table.insert(leaderboard, { name = player.Name, score = playerTotalScore(_state, player) })
	end

	-- Vote progress (only meaningful for live encounters, not intro).
	local promptVotesIn = 0
	if enc and not enc.isIntro and enc.votes then
		for _ in enc.votes do
			promptVotesIn += 1
		end
	end

	Remotes.event("MatchUpdate"):FireAllClients({
		mapId = Maps.BLOCK_PARTY,
		state = {
			friendHealth = hum and hum.Health or 0,
			friendMaxHealth = hum and hum.MaxHealth or 1,
			friendConfidence = _state.friendConfidence,
			friendMaxConfidence = _state.friendMaxConfidence,
			friendPosition = hrp and hrp.Position or Vector3.new(),
			waypointIdx = _state.waypointIdx,
			waypointTotal = #ctx.mapRefs.waypoints,
			bulliesCleared = _state.bulliesCleared,
			bulliesRemaining = #_state.bullies,
			phase = _state.phase,
			promptComboCount = (enc and not enc.isIntro) and #enc.bullies or 0,
			promptVotesIn = promptVotesIn,
			promptVotesTotal = #_state.players,
			bystandersInvited = _state.bystandersInvited,
			bystandersMax = BYSTANDER_MAX_PER_MATCH,
			leaderboard = leaderboard,
		},
	})
end

local function startMainLoop(ctx)
	_state.updateThread = task.spawn(function()
		local lastBroadcast = 0
		while _state.active do
			local dt = RunService.Heartbeat:Wait()
			local now = os.clock()

			if _state.friend then
				for _, bully in _state.bullies do
					tickBully(bully, dt)
				end
				for _, bystander in _state.bystanders do
					tickBystander(bystander, dt)
				end
			end

			if _state.phase == "Walk" and not _state.pendingEncounter then
				tickFriend(dt)
				checkEncounterTrigger()
			elseif
				_state.phase == "Encounter"
				and _state.pendingEncounter
				and not _state.pendingEncounter.resolved
			then
				checkEncounterTrigger()
			end

			tickConfidence(dt)
			tickPassiveScore(dt)
			tickFinishCrowd()

			-- Limb animation pass — runs LAST so it has the final word on each
			-- character's leg/arm CFrames after movement + finish-crowd hops.
			-- Idle characters get intensity=0 and naturally settle to rest pose.
			-- During Encounter phase we skip FRIEND entirely so per-player
			-- client-side resolve animations (stagger / no-stagger) aren't
			-- fighting server limb writes that would replicate over them.
			if _state.friend and _state.phase ~= "Encounter" then
				local friendMoving = (_state.phase == "Walk")
				CharacterFactory.tickWalk(_state.friend, dt, friendMoving and 1.0 or 0, 6)
			end
			for _, bully in _state.bullies do
				if bully and bully.Parent then
					local moving = not bully:GetAttribute("InEncounter")
					CharacterFactory.tickWalk(bully, dt, moving and 1.2 or 0, 10)
				end
			end
			for _, bystander in _state.bystanders do
				if bystander and bystander.Parent then
					local entry = _state.bystanderState[bystander]
					local moving = entry and entry.followingPlayer ~= nil
					CharacterFactory.tickWalk(bystander, dt, moving and 1.0 or 0, 7)
				end
			end
			for _, fan in _state.cheerCrowd do
				if fan and fan.Parent then
					CharacterFactory.tickCheer(fan, dt)
				end
			end

			if _state.pendingEncounter and not _state.pendingEncounter.resolved then
				if os.time() >= _state.pendingEncounter.endsAt then
					if _state.pendingEncounter.isIntro then
						resolveIntro()
					else
						-- Timer up: tally with whoever voted; non-voters auto-fail.
						resolveEncounter()
					end
				end
			end

			-- Post-resolve cleanup: when the resolve hold elapses, drop the
			-- pendingEncounter and resume Walk. Driven from the loop rather
			-- than a task.delay closure so a transient error can't leave
			-- the match stuck in Encounter phase.
			local pe = _state.pendingEncounter
			if pe and pe.resolved and pe.cleanupAt and now >= pe.cleanupAt then
				_state.pendingEncounter = nil
				_state.phase = "Walk"
			end

			checkEndConditions(ctx)

			if now - lastBroadcast > 0.4 then
				broadcastUpdate(ctx)
				lastBroadcast = now
			end
		end
	end)
end

-- ============================================================================
-- INPUT WIRE
-- ============================================================================

local function wireRemotes()
	local voteConn = Remotes.event("PromptVote").OnServerEvent
		:Connect(function(player, promptId, optionIdx)
			if not _state or not _state.active then
				return
			end
			local enc = _state.pendingEncounter
			if not enc or enc.id ~= promptId then
				return
			end
			-- Intro is single-player-style: any accept triggers resolution.
			if enc.isIntro then
				resolveIntro()
				return
			end
			-- Encounter votes are per-player: record this player's choice and
			-- only resolve once everyone in the match has weighed in. No vote
			-- changes — first answer is locked.
			if enc.votes[player] then
				return
			end
			enc.votes[player] = tonumber(optionIdx) or 0
			maybeResolveOnAllVotes()
		end)
	table.insert(_state.connections, voteConn)

	local reassureConn = Remotes.event("Reassure").OnServerEvent:Connect(function(player)
		if not _state or not _state.active then
			return
		end
		handleReassure(player)
	end)
	table.insert(_state.connections, reassureConn)

	local waveConn = Remotes.event("WaveBystander").OnServerEvent:Connect(function(player)
		if not _state or not _state.active then
			return
		end
		handleWave(player)
	end)
	table.insert(_state.connections, waveConn)
end

-- ============================================================================
-- LIFECYCLE
-- ============================================================================

-- Snapshot scoreboard for MatchService:forceEnd. Returns the same per-player
-- total the natural endMatch path uses, so the standings stay consistent.
function BlockParty.currentScores(): { [Player]: number }
	if not _state then
		return {}
	end
	return perPlayerScore(_state)
end

function BlockParty.start(players: { Player }, ctx)
	_state = defaultState()
	_state.active = true
	_state.ctx = ctx
	_state.players = players
	_state.matchEnded = false
	_state.phase = "Setup"

	for _, player in players do
		ctx.combat:setTeam(player, "DEFENDER")
		ctx.combat:setEligible(player, true)
		_state.playerScores[player] = { combo = 0, bonus = 0, bestCombo = 0 }
	end

	local waypoints = ctx.mapRefs.waypoints
	local roadTopY = ctx.mapRefs.roadTopY
	_state.friend = CharacterFactory.buildFriend(
		ctx.mapRefs.root,
		Vector3.new(waypoints[1].X, roadTopY, waypoints[1].Z),
		GameConfig.BLOCK_PARTY_FRIEND_HEALTH
	)
	_state.waypointIdx = 2

	spawnBullies(ctx)
	spawnBystanders(ctx)
	spawnFinishCrowd(ctx)
	wireRemotes()
	startMainLoop(ctx)

	task.delay(1.0, function()
		if _state and _state.active then
			_state.phase = "Intro"
			fireIntro()
		end
	end)
end

function BlockParty.stop()
	if not _state then
		return
	end
	_state.active = false
	disconnectAll()
	if _state.friend and _state.friend.Parent then
		_state.friend:Destroy()
	end
	for _, bully in _state.bullies do
		if bully and bully.Parent then
			bully:Destroy()
		end
	end
	for _, bystander in _state.bystanders do
		if bystander and bystander.Parent then
			bystander:Destroy()
		end
	end
	for _, fan in _state.cheerCrowd do
		if fan and fan.Parent then
			fan:Destroy()
		end
	end
	_state = nil
end

return BlockParty
