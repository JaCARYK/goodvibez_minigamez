--!strict
-- BOT HUNT gameplay — 3D social deduction.
-- Phase 1 (Role Reveal, 4s): bots get a private "YOU'RE A BOT" toast.
-- Phase 2 (Mingle + Challenges, ~90s): every ~25s a "PICK A COLOR" challenge
--   fires. Humans pick freely from 6; bots are auto-assigned a pick from the
--   warm-color subset (1-3). Each player's picks accrue as colored billboards
--   over their head — that's how observers spot bots over multiple rounds.
-- Phase 3 (Vote, 25s): UI lets every player vote one suspect.
-- Phase 4 (Reveal, 8s): top-voted player kicked; players win if all kicked
--   are bots, otherwise bots win.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local BotHunt = {
	matchSeconds = 200, -- soft cap; phases handle actual ending
}

local COLOR_OPTIONS = {
	{ name = "RED", color = Color3.fromRGB(230, 70, 70) },
	{ name = "ORANGE", color = Color3.fromRGB(255, 140, 60) },
	{ name = "YELLOW", color = Color3.fromRGB(255, 220, 80) },
	{ name = "GREEN", color = Color3.fromRGB(80, 220, 100) },
	{ name = "BLUE", color = Color3.fromRGB(80, 200, 255) },
	{ name = "PURPLE", color = Color3.fromRGB(180, 130, 255) },
}
local BOT_COLOR_POOL = { 1, 2, 3 } -- bots only ever pick warm colors

local _state: any = nil

local function defaultState()
	return {
		active = false,
		ctx = nil :: any,
		players = {} :: { Player },
		bots = {} :: { [Player]: boolean },
		picksByPlayer = {} :: { [Player]: { number } }, -- ordered list of color indices each round
		votes = {} :: { [Player]: Player }, -- voter -> voted
		currentChallenge = nil :: any,
		challengeIdx = 0,
		matchEnded = false,
		phaseConnections = {} :: { RBXScriptConnection },
	}
end

local function disconnectAll()
	for _, c in _state.phaseConnections do
		pcall(function()
			c:Disconnect()
		end)
	end
	_state.phaseConnections = {}
end

local function pickBotCount(numPlayers: number): number
	if numPlayers <= 2 then
		return 1
	elseif numPlayers <= 5 then
		return 1
	else
		return 2
	end
end

local function assignBots(players: { Player }): { [Player]: boolean }
	local count = pickBotCount(#players)
	local out: { [Player]: boolean } = {}
	local pool = table.clone(players)
	for _ = 1, count do
		if #pool == 0 then
			break
		end
		local idx = math.random(1, #pool)
		local p = pool[idx]
		out[p] = true
		table.remove(pool, idx)
	end
	return out
end

local function fireToPlayer(player: Player, payload: any)
	Remotes.event("BotHuntEvent"):FireClient(player, payload)
end

local function fireToAll(payload: any)
	Remotes.event("BotHuntEvent"):FireAllClients(payload)
end

local function broadcastPhase(phase: string, extra: any?)
	local payload = { type = "Phase", phase = phase }
	if extra then
		for k, v in extra do
			payload[k] = v
		end
	end
	fireToAll(payload)
end

local function spawnBadge(player: Player, colorIdx: number, slot: number, parent: Instance)
	local character = player.Character
	if not character then
		return
	end
	local head = character:FindFirstChild("Head") :: BasePart?
	if not head then
		return
	end
	local opt = COLOR_OPTIONS[colorIdx]
	if not opt then
		return
	end

	local badge = Instance.new("Part")
	badge.Name = "ColorBadge_" .. tostring(slot)
	badge.Size = Vector3.new(1, 1, 1)
	badge.Material = Enum.Material.Neon
	badge.Color = opt.color
	badge.Anchored = false
	badge.CanCollide = false
	badge.Massless = true
	badge.Shape = Enum.PartType.Ball
	badge.Parent = parent

	local attach1 = Instance.new("Attachment")
	attach1.Position = Vector3.new(0, head.Size.Y * 0.6 + 1.5 + (slot - 1) * 1.2, 0)
	attach1.Parent = head

	local attach2 = Instance.new("Attachment")
	attach2.Parent = badge

	local rope = Instance.new("AlignPosition")
	rope.Mode = Enum.PositionAlignmentMode.TwoAttachment
	rope.Attachment0 = attach2
	rope.Attachment1 = attach1
	rope.Responsiveness = 50
	rope.MaxForce = 100000
	rope.Parent = badge

	-- Auto-cleanup if character changes.
	character.AncestryChanged:Connect(function()
		if not character.Parent then
			pcall(function()
				badge:Destroy()
			end)
			pcall(function()
				attach1:Destroy()
			end)
		end
	end)
end

local function clearBadgesForPlayer(player: Player, parent: Instance)
	local character = player.Character
	if not character then
		return
	end
	local head = character:FindFirstChild("Head")
	if head then
		for _, attach in head:GetChildren() do
			if attach:IsA("Attachment") and attach.Name == "" then
				-- Skip default attachments; we never named ours so they all read "" but
				-- we delete via badge cleanup below.
			end
		end
	end
	for _, child in parent:GetChildren() do
		if
			child.Name:sub(1, 12) == "ColorBadge_"
			and child:GetAttribute("OwnerUserId") == player.UserId
		then
			child:Destroy()
		end
	end
end

local function startChallenge(challengeId: number, parent: Instance)
	local endsAt = os.time() + 7
	_state.currentChallenge = {
		id = challengeId,
		endsAt = endsAt,
		picks = {} :: { [Player]: number },
	}

	-- Auto-pick for bots immediately (they always pick from the warm pool).
	for player in _state.bots do
		_state.currentChallenge.picks[player] = BOT_COLOR_POOL[math.random(1, #BOT_COLOR_POOL)]
	end

	fireToAll({
		type = "ChallengeStart",
		id = challengeId,
		endsAt = endsAt,
		options = COLOR_OPTIONS,
	})

	task.wait(7)
	if not _state.active or _state.currentChallenge == nil or _state.currentChallenge.id ~= challengeId then
		return
	end

	-- Default any non-pickers (humans who didn't vote in time) to a random color.
	for _, player in _state.players do
		if not _state.currentChallenge.picks[player] then
			_state.currentChallenge.picks[player] = math.random(1, #COLOR_OPTIONS)
		end
	end

	-- Persist + spawn floating badges.
	local revealPicks: { [string]: number } = {}
	for player, idx in _state.currentChallenge.picks do
		_state.picksByPlayer[player] = _state.picksByPlayer[player] or {}
		table.insert(_state.picksByPlayer[player], idx)
		revealPicks[tostring(player.UserId)] = idx
		local slot = #_state.picksByPlayer[player]
		spawnBadge(player, idx, slot, parent)
	end

	fireToAll({
		type = "ChallengeReveal",
		id = challengeId,
		picks = revealPicks,
		options = COLOR_OPTIONS,
	})

	_state.currentChallenge = nil
end

local function startVote()
	local endsAt = os.time() + 25
	local candidates = {}
	for _, player in _state.players do
		table.insert(candidates, {
			name = player.Name,
			displayName = player.DisplayName,
			userId = player.UserId,
		})
	end

	fireToAll({
		type = "VoteStart",
		endsAt = endsAt,
		candidates = candidates,
	})

	task.wait(25)
end

local function tallyVotes(): { [Player]: number }
	local counts: { [Player]: number } = {}
	for _voter, target in _state.votes do
		counts[target] = (counts[target] or 0) + 1
	end
	return counts
end

local function startReveal(ctx)
	local counts = tallyVotes()
	-- Determine kicked: whoever has the most votes (1 player, ties broken by random).
	local highest = 0
	local kickedSet: { [Player]: boolean } = {}
	for player, count in counts do
		if count > highest then
			kickedSet = { [player] = true }
			highest = count
		elseif count == highest then
			kickedSet[player] = true
		end
	end

	-- Determine win: players win if every kicked player was a bot AND at least one bot was kicked.
	local kickedAny = false
	local nonBotKicked = false
	local botsKicked = 0
	for player in kickedSet do
		kickedAny = true
		if _state.bots[player] then
			botsKicked += 1
		else
			nonBotKicked = true
		end
	end
	local playersWon = (botsKicked > 0) and (not nonBotKicked)

	-- Build payload.
	local botUserIds = {}
	for player in _state.bots do
		table.insert(botUserIds, player.UserId)
	end
	local kickedUserIds = {}
	for player in kickedSet do
		table.insert(kickedUserIds, player.UserId)
	end
	local voteCountsByUserId: { [string]: number } = {}
	for player, count in counts do
		voteCountsByUserId[tostring(player.UserId)] = count
	end

	fireToAll({
		type = "VoteReveal",
		bots = botUserIds,
		kicked = kickedUserIds,
		playersWon = playersWon,
		voteCounts = voteCountsByUserId,
	})

	task.wait(8)

	-- Per-player score.
	local perPlayer: { [Player]: number } = {}
	for _, player in _state.players do
		if _state.bots[player] then
			perPlayer[player] = playersWon and 100 or 1000
		else
			perPlayer[player] = playersWon and 1000 or 200
		end
	end

	local headline = playersWon and "BOTS EXPOSED · HUMANS WIN" or "BOTS BLENDED IN · BOTS WIN"
	if not kickedAny then
		headline = "NO VOTES CAST · BOTS WIN BY DEFAULT"
	end
	ctx.endMatch(headline, perPlayer)
end

local function wireActionRemote(parent: Instance)
	local conn = Remotes.event("BotHuntAction").OnServerEvent:Connect(function(player, action)
		if not _state or not _state.active then
			return
		end
		if typeof(action) ~= "table" then
			return
		end
		if action.type == "ChallengePick" and _state.currentChallenge then
			-- Bots can't override their auto-pick.
			if _state.bots[player] then
				return
			end
			if action.id ~= _state.currentChallenge.id then
				return
			end
			local idx = tonumber(action.optionIdx)
			if idx and idx >= 1 and idx <= #COLOR_OPTIONS then
				_state.currentChallenge.picks[player] = idx
			end
		elseif action.type == "VoteCast" then
			local target: Player? = nil
			for _, candidate in _state.players do
				if candidate.UserId == action.targetUserId then
					target = candidate
					break
				end
			end
			if target and target ~= player then
				_state.votes[player] = target
			end
		end
	end)
	table.insert(_state.phaseConnections, conn)
end

function BotHunt.start(players: { Player }, ctx)
	_state = defaultState()
	_state.active = true
	_state.ctx = ctx
	_state.players = players
	_state.bots = assignBots(players)

	-- No combat in BotHunt — disable splat fire for everyone.
	for _, player in players do
		ctx.combat:setEligible(player, false)
		ctx.combat:setTeam(player, nil)
		-- Spawn at hangout center.
		if player.Character then
			local hrp = player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if hrp then
				local jitter = Vector3.new(math.random(-10, 10), 0, math.random(-10, 10))
				hrp.CFrame = ctx.mapRefs.spawnCFrame + jitter + Vector3.new(0, 4, 0)
			end
		end
	end

	wireActionRemote(ctx.mapRefs.root)

	-- ROLE REVEAL (private to bots).
	for player, _ in _state.bots do
		fireToPlayer(player, { type = "RoleReveal", isBot = true })
	end
	for _, player in players do
		if not _state.bots[player] then
			fireToPlayer(player, { type = "RoleReveal", isBot = false })
		end
	end
	broadcastPhase("RoleReveal", { roleRevealEndsAt = os.time() + 4 })

	task.spawn(function()
		task.wait(4)
		if not _state.active then
			return
		end

		-- MINGLE + CHALLENGES.
		broadcastPhase("Mingle", { endsAt = os.time() + 90 })
		local challengeTimes = { 18, 45, 72 }
		local lastTime = 0
		for _, t in challengeTimes do
			local wait = t - lastTime
			task.wait(wait)
			if not _state.active then
				return
			end
			_state.challengeIdx += 1
			startChallenge(_state.challengeIdx, ctx.mapRefs.root)
			lastTime = t + 7 -- challenge consumed 7s
		end
		-- Wait the rest of mingle.
		task.wait(math.max(0, 90 - (lastTime)))
		if not _state.active then
			return
		end

		-- VOTE.
		broadcastPhase("Vote")
		startVote()
		if not _state.active then
			return
		end

		-- REVEAL.
		broadcastPhase("Reveal")
		startReveal(ctx)
	end)
end

function BotHunt.stop()
	if not _state then
		return
	end
	_state.active = false
	disconnectAll()
	-- Clean up stray badges from the map root.
	if _state.ctx and _state.ctx.mapRefs and _state.ctx.mapRefs.root then
		for _, child in _state.ctx.mapRefs.root:GetDescendants() do
			if child.Name:sub(1, 12) == "ColorBadge_" then
				child:Destroy()
			end
		end
	end
	_state = nil
end

return BotHunt
