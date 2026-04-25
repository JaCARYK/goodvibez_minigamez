--!strict
-- Block Party gameplay — co-op zombie-escort with prompt voting.
-- FRIEND walks the track; zombies spawn from alleys and chase FRIEND;
-- players defend by shooting; periodic prompts halt FRIEND and present
-- 4 physical answer pads — players stand on a pad to vote.
-- Good answer → FRIEND speed boost, lighter spawns. Bad answer → all
-- defenders take damage, spawns intensify. Reach the finish to win.

local Players = game:GetService("Players")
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
	matchSeconds = 360, -- soft cap; usually ends on finish line or FRIEND death
}

local PAD_COLORS = {
	Color3.fromRGB(255, 90, 110), -- A: red
	Color3.fromRGB(80, 200, 255), -- B: cyan
	Color3.fromRGB(255, 220, 80), -- C: yellow
	Color3.fromRGB(180, 130, 255), -- D: purple
}

-- All mutable match state lives on _state. Reset in stop().
local _state: any = nil

local function defaultState()
	return {
		active = false,
		ctx = nil :: any,
		players = {} :: { Player },
		friend = nil :: Model?,
		zombies = {} :: { [Model]: { lastDamageAt: number } },
		waypointIdx = 1,
		friendSpeedMult = 1.0,
		boostUntil = 0,
		nextSpawnAt = 0,
		spawnIntensity = 1.0,
		nextPromptAt = 0,
		currentPrompt = nil :: any,
		answerPads = {} :: { [number]: Part },
		voteEndsAt = 0,
		score = 0, -- zombies killed
		distance = 0,
		matchEnded = false,
		connections = {} :: { RBXScriptConnection },
		updateThread = nil :: thread?,
		promptCounter = 0,
		zombieKillsByShooter = {} :: { [Player]: number },
	}
end

local function disconnectAll()
	for _, c in _state.connections do
		pcall(function()
			c:Disconnect()
		end)
	end
	_state.connections = {}
end

local function clearAnswerPads()
	for _, pad in _state.answerPads do
		if pad and pad.Parent then
			pad:Destroy()
		end
	end
	_state.answerPads = {}
end

local function spawnAnswerPads(centerPos: Vector3, parent: Instance)
	clearAnswerPads()
	-- Place 4 pads in a line on one side of FRIEND, parallel to the road.
	-- Layout: at -X*1.5 stud spacing centered around FRIEND, on the +Z sidewalk.
	local sidewalkZ = 22
	for i = 1, 4 do
		local offsetX = (i - 2.5) * 7
		local pos = Vector3.new(centerPos.X + offsetX, 0.6, centerPos.Z + sidewalkZ * 0.6)
		local pad = Instance.new("Part")
		pad.Name = "AnswerPad_" .. i
		pad.Size = Vector3.new(6, 1.2, 6)
		pad.CFrame = CFrame.new(pos)
		pad.Anchored = true
		pad.CanCollide = true
		pad.Material = Enum.Material.Neon
		pad.Color = PAD_COLORS[i]
		pad.TopSurface = Enum.SurfaceType.Smooth
		pad.Parent = parent
		pad:SetAttribute("OptionIndex", i)

		-- Letter on top.
		local sg = Instance.new("SurfaceGui")
		sg.Face = Enum.NormalId.Top
		sg.LightInfluence = 0
		sg.PixelsPerStud = 50
		sg.Parent = pad
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Text = string.char(string.byte("A") + (i - 1))
		label.TextColor3 = Color3.fromRGB(20, 18, 30)
		label.TextScaled = true
		label.Font = Enum.Font.LuckiestGuy
		label.Parent = sg

		_state.answerPads[i] = pad
	end
end

local function countPlayersOnPad(pad: Part): number
	local count = 0
	local halfX = pad.Size.X * 0.5 + 1
	local halfZ = pad.Size.Z * 0.5 + 1
	for _, player in _state.players do
		local character = player.Character
		local hrp = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hrp then
			local rel = hrp.Position - pad.Position
			if math.abs(rel.X) < halfX and math.abs(rel.Z) < halfZ and math.abs(rel.Y) < 6 then
				count += 1
			end
		end
	end
	return count
end

local function tickFriend(dt: number)
	if not _state.friend or not _state.active then
		return
	end
	if _state.currentPrompt then
		return -- frozen during vote
	end
	local hum = _state.friend:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return
	end
	local hrp = _state.friend:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end
	local waypoints = _state.ctx.mapRefs.waypoints
	local target = waypoints[_state.waypointIdx]
	if not target then
		return
	end

	local toTarget = target - hrp.Position
	local distance = toTarget.Magnitude
	local speed = GameConfig.BLOCK_PARTY_FRIEND_BASE_SPEED * _state.friendSpeedMult
	local move = math.min(distance, speed * dt)
	if distance < 0.5 then
		_state.waypointIdx = _state.waypointIdx + 1
		_state.distance = _state.distance + 1
		return
	end
	local dir = toTarget.Unit
	local newPos = hrp.Position + dir * move
	-- Smooth turning: face along travel direction.
	local lookCF = CFrame.lookAt(newPos, newPos + dir)
	hrp.CFrame = lookCF
end

local function spawnZombie(ctx)
	if not _state.active or not _state.friend then
		return
	end
	local spawns = ctx.mapRefs.zombieSpawns
	if not spawns or #spawns == 0 then
		return
	end
	local cf = spawns[math.random(1, #spawns)]
	local zombie = CharacterFactory.buildZombie(ctx.mapRefs.root, cf.Position + Vector3.new(0, 1, 0), 50)
	_state.zombies[zombie] = { lastDamageAt = 0 }

	-- Track kills for scoring + cleanup on death.
	local hum = zombie:FindFirstChildOfClass("Humanoid")
	if hum then
		hum.Died:Connect(function()
			_state.zombies[zombie] = nil
			_state.score = _state.score + 1
			task.delay(2, function()
				if zombie.Parent then
					zombie:Destroy()
				end
			end)
		end)
	end
end

local function tickZombies(dt: number)
	if not _state.friend then
		return
	end
	local friendHRP = _state.friend:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not friendHRP then
		return
	end
	local friendHum = _state.friend:FindFirstChildOfClass("Humanoid")
	if not friendHum or friendHum.Health <= 0 then
		return
	end
	for zombie, meta in _state.zombies do
		local zhrp = zombie:FindFirstChild("HumanoidRootPart") :: BasePart?
		local zhum = zombie:FindFirstChildOfClass("Humanoid")
		if not zhrp or not zhum or zhum.Health <= 0 then
			continue
		end
		local toFriend = friendHRP.Position - zhrp.Position
		local dist = toFriend.Magnitude
		local zSpeed = 7
		if dist > 4 then
			local dir = toFriend.Unit
			local newPos = zhrp.Position + dir * math.min(zSpeed * dt, dist)
			zhrp.CFrame = CFrame.lookAt(newPos, newPos + dir)
		else
			-- Attack: damage FRIEND once per second per zombie.
			local now = os.clock()
			if now - meta.lastDamageAt > 1.0 then
				meta.lastDamageAt = now
				friendHum:TakeDamage(8)
			end
		end
	end
end

local function tickSpawns(now: number, ctx)
	if now < _state.nextSpawnAt then
		return
	end
	local interval = math.max(1.5, 4.5 / _state.spawnIntensity)
	_state.nextSpawnAt = now + interval
	local count = math.random(1, math.max(1, math.floor(_state.spawnIntensity + 0.5)))
	for _ = 1, count do
		spawnZombie(ctx)
	end
end

local function dispatchPrompt()
	if _state.currentPrompt then
		return
	end
	_state.promptCounter += 1
	local choice = PromptConfig.random()
	local promptId = "p_" .. tostring(_state.promptCounter)
	_state.currentPrompt = {
		id = promptId,
		question = choice.question,
		options = choice.options,
	}
	_state.voteEndsAt = os.time() + GameConfig.BLOCK_PARTY_VOTE_WINDOW

	-- Anchor the answer pads near FRIEND.
	local hrp = _state.friend and _state.friend:FindFirstChild("HumanoidRootPart") :: BasePart?
	if hrp then
		spawnAnswerPads(hrp.Position, _state.ctx.mapRefs.root)
	end

	Remotes.event("PromptShow"):FireAllClients({
		id = promptId,
		question = choice.question,
		options = choice.options,
		endsAt = _state.voteEndsAt,
	})
end

local function resolvePrompt()
	local prompt = _state.currentPrompt
	if not prompt then
		return
	end

	-- Tally pad standings.
	local tallies = { 0, 0, 0, 0 }
	for i, pad in _state.answerPads do
		tallies[i] = countPlayersOnPad(pad)
	end

	-- Find winning pad (ties broken by lowest index).
	local winningIdx = 1
	local maxCount = -1
	for i, c in tallies do
		if c > maxCount then
			maxCount = c
			winningIdx = i
		end
	end

	local winningOption = prompt.options[winningIdx]
	local wasGood = winningOption and winningOption.good or false

	if maxCount <= 0 then
		-- No one voted. Treat as a missed answer (bad).
		wasGood = false
	end

	if wasGood then
		_state.boostUntil = os.time() + 30
		_state.friendSpeedMult = GameConfig.BLOCK_PARTY_FRIEND_BOOST_MULT
		_state.spawnIntensity = math.max(0.6, _state.spawnIntensity - 0.2)
	else
		-- Damage everyone; intensify zombie spawns.
		for _, player in _state.players do
			local character = player.Character
			local hum = character and character:FindFirstChildOfClass("Humanoid")
			if hum and hum.Health > 0 then
				hum:TakeDamage(GameConfig.BLOCK_PARTY_BAD_ANSWER_DAMAGE)
			end
		end
		_state.spawnIntensity = _state.spawnIntensity + 0.4
	end

	Remotes.event("PromptResolve"):FireAllClients({
		id = prompt.id,
		winningIndex = winningIdx,
		wasGood = wasGood,
		tallies = tallies,
	})

	_state.currentPrompt = nil
	clearAnswerPads()
	_state.nextPromptAt = os.time() + GameConfig.BLOCK_PARTY_PROMPT_INTERVAL
end

local function tickPrompts(now: number)
	if _state.currentPrompt then
		if now >= _state.voteEndsAt then
			resolvePrompt()
		end
		return
	end
	if now >= _state.nextPromptAt then
		dispatchPrompt()
	end
end

local function tickBoost(now: number)
	if _state.friendSpeedMult > 1.0 and now > _state.boostUntil then
		_state.friendSpeedMult = 1.0
	end
end

local function checkEndConditions(ctx)
	if _state.matchEnded then
		return
	end
	-- FRIEND died.
	local hum = _state.friend and _state.friend:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		_state.matchEnded = true
		_state.active = false
		ctx.endMatch("FRIEND DIDN'T MAKE IT", _state:_perPlayerScore())
		return
	end
	-- Reached finish line (last waypoint passed).
	if _state.waypointIdx > #ctx.mapRefs.waypoints then
		_state.matchEnded = true
		_state.active = false
		ctx.endMatch("FRIEND TOUCHED GRASS!", _state:_perPlayerScore())
		return
	end
end

function _state:_perPlayerScore(): { [Player]: number }
	-- Score = waypoints reached × 100 + total zombie kills (shared) × 5.
	local base = (_state.waypointIdx - 1) * 100 + _state.score * 5
	local out: { [Player]: number } = {}
	for _, player in _state.players do
		out[player] = base
	end
	return out
end

local function broadcastUpdate(ctx)
	local hum = _state.friend and _state.friend:FindFirstChildOfClass("Humanoid")
	local hrp = _state.friend and _state.friend:FindFirstChild("HumanoidRootPart") :: BasePart?
	Remotes.event("MatchUpdate"):FireAllClients({
		mapId = Maps.BLOCK_PARTY,
		state = {
			friendHealth = hum and hum.Health or 0,
			friendMaxHealth = hum and hum.MaxHealth or 1,
			friendPosition = hrp and hrp.Position or Vector3.new(),
			waypointIdx = _state.waypointIdx,
			waypointTotal = #ctx.mapRefs.waypoints,
			zombieKills = _state.score,
			boostActive = _state.friendSpeedMult > 1.0,
		},
	})
end

local function startMainLoop(ctx)
	_state.updateThread = task.spawn(function()
		local lastBroadcast = 0
		while _state.active do
			local dt = RunService.Heartbeat:Wait()
			local now = os.clock()
			tickFriend(dt)
			tickZombies(dt)
			tickSpawns(os.time(), ctx)
			tickPrompts(os.time())
			tickBoost(os.time())
			checkEndConditions(ctx)
			if now - lastBroadcast > 0.4 then
				broadcastUpdate(ctx)
				lastBroadcast = now
			end
		end
	end)
end

local function wireVoteRemote()
	-- Vote remote is mostly a courtesy "hey I picked X" — the actual vote is the
	-- physical pad. We listen anyway so the UI can show real-time pad confirmation.
	local conn = Remotes.event("PromptVote").OnServerEvent:Connect(function(_player, _promptId, _optionIdx)
		-- Accept silently. Pad-stand is the source of truth.
	end)
	table.insert(_state.connections, conn)
end

function BlockParty.start(players: { Player }, ctx)
	_state = defaultState()
	_state.active = true
	_state.ctx = ctx
	_state.players = players
	_state.matchEnded = false
	_state.nextSpawnAt = os.time() + 4
	_state.nextPromptAt = os.time() + GameConfig.BLOCK_PARTY_PROMPT_INTERVAL

	-- All players are on the same team for friendly-fire avoidance.
	for _, player in players do
		ctx.combat:setTeam(player, "DEFENDER")
		ctx.combat:setEligible(player, true)
	end

	-- Spawn FRIEND at the first waypoint.
	local waypoints = ctx.mapRefs.waypoints
	_state.friend = CharacterFactory.buildFriend(
		ctx.mapRefs.root,
		waypoints[1] + Vector3.new(0, 0.5, 0),
		GameConfig.BLOCK_PARTY_FRIEND_HEALTH
	)
	_state.waypointIdx = 2

	wireVoteRemote()
	startMainLoop(ctx)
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
	for zombie, _ in _state.zombies do
		if zombie and zombie.Parent then
			zombie:Destroy()
		end
	end
	clearAnswerPads()
	_state = nil
end

return BlockParty
