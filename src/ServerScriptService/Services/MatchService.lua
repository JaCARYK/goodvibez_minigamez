--!strict
-- Generic match state machine. Owns the Lobby → Countdown → Match → Results loop
-- and dispatches per-map logic to registered map modules.
--
-- Each map module exports:
--   .start(players: { Player }, ctx: MatchCtx)    — wires gameplay
--   .stop()                                        — tears down
-- The map module calls ctx.endMatch(headline, perPlayerScore) when done.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local MatchService = {}
MatchService.__index = MatchService

export type MatchCtx = {
	mapRefs: any,
	combat: any,
	score: any,
	endMatch: (headline: string, perPlayerScore: { [Player]: number }, winners: { Player }?) -> (),
}

function MatchService.new(combatService, scoreService, sessionStatsService, partyService)
	local self = setmetatable({}, MatchService)
	self._combat = combatService
	self._score = scoreService
	self._stats = sessionStatsService -- optional
	self._party = partyService -- optional; used to credit per-party played-maps
	self._maps = {} :: { [string]: any } -- mapId -> { module, refs, builder }
	self._currentMapId = nil :: string?
	self._currentPlayers = {} :: { Player }
	self._currentEnded = false
	self._hubSpawnCFrame = nil :: CFrame?
	return self
end

function MatchService:registerMap(mapId: string, mapModule, mapRefs: any)
	self._maps[mapId] = { module = mapModule, refs = mapRefs }
end

function MatchService:setHubSpawn(cframe: CFrame)
	self._hubSpawnCFrame = cframe
end

function MatchService:isInMatch(): boolean
	return self._currentMapId ~= nil
end

-- God-command hook: end the current match using whatever the map module
-- reports as its current scoreboard. Used to fast-forward through a demo
-- without breaking the win/cert pipeline.
function MatchService:forceEnd(reason: string?)
	if not self._currentMapId then
		return false
	end
	local registered = self._maps[self._currentMapId]
	local scores: { [Player]: number } = {}
	if registered and registered.module.currentScores then
		local ok, snap = pcall(registered.module.currentScores)
		if ok and typeof(snap) == "table" then
			scores = snap
		end
	end
	self:_endMatch(reason or "MATCH CUT EARLY", scores)
	return true
end

-- Demo-time admin hook: force-end the current match with `winner` credited as
-- the sole winner (so they get a +1 win on the session leaderboard / cert).
-- Their score is bumped just enough to clear the inferred-winner threshold,
-- but the explicit winners list is what actually counts.
function MatchService:forceEndWithWinner(winner: Player, reason: string?): boolean
	if not self._currentMapId then
		return false
	end
	local registered = self._maps[self._currentMapId]
	local scores: { [Player]: number } = {}
	if registered and registered.module.currentScores then
		local ok, snap = pcall(registered.module.currentScores)
		if ok and typeof(snap) == "table" then
			scores = snap
		end
	end
	scores[winner] = math.max(scores[winner] or 0, 1)
	self:_endMatch(reason or "DEMO WIN", scores, { winner })
	return true
end

function MatchService:currentMapId(): string?
	return self._currentMapId
end

local function teleportToCFrame(player: Player, cframe: CFrame)
	local character = player.Character
	if not character then
		return
	end
	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if hrp then
		hrp.CFrame = cframe + Vector3.new(0, 4, 0)
	end
end

function MatchService:start(mapId: string, players: { Player })
	local registered = self._maps[mapId]
	if not registered then
		warn("[MatchService] No map registered for", mapId)
		return
	end
	if self._currentMapId then
		warn("[MatchService] Match already running")
		return
	end

	self._currentMapId = mapId
	self._currentPlayers = players
	self._currentEnded = false

	-- Mark mapsPlayed up front so cert eligibility doesn't depend on the match
	-- running to natural completion (matters for the demo run where /end and
	-- /win are how each game ends).
	if self._stats then
		self._stats:recordMatchStart(mapId, players)
	end

	local meta = Maps.META[mapId]
	local matchSeconds = registered.module.matchSeconds or 180
	local startingAt = os.time() + GameConfig.QUEUE_COUNTDOWN_SECONDS

	-- Countdown phase: snap players to map spawn + freeze them with a heads-up.
	for _, player in players do
		self._combat:setEligible(player, false)
		if registered.refs and registered.refs.spawnCFrame then
			teleportToCFrame(player, registered.refs.spawnCFrame)
		end
	end
	Remotes.event("MatchStart"):FireAllClients({
		mapId = mapId,
		title = meta.title,
		subtitle = meta.subtitle,
		theme = meta.theme,
		startingAt = startingAt,
		endsAt = startingAt + matchSeconds,
	})

	task.wait(GameConfig.QUEUE_COUNTDOWN_SECONDS)

	if not self._currentMapId then
		return
	end

	-- Match phase.
	for _, player in players do
		self._combat:setEligible(player, true)
	end
	self._combat:setMode(mapId)

	local ctx: MatchCtx
	ctx = {
		mapRefs = registered.refs,
		combat = self._combat,
		score = self._score,
		endMatch = function(headline, perPlayerScore, winners)
			self:_endMatch(headline, perPlayerScore, winners)
		end,
	}

	local ok, err = pcall(function()
		registered.module.start(players, ctx)
	end)
	if not ok then
		warn("[MatchService] Map start errored:", err)
		self:_endMatch("MAP CRASHED", {})
	end
end

-- Default winner heuristic when the map module didn't pass one explicitly:
-- highest score wins, ties co-win, but a top score of 0 means nobody won.
local function inferWinners(players: { Player }, perPlayerScore: { [Player]: number }): { Player }
	local maxScore = 0
	for _, p in players do
		local s = perPlayerScore[p] or 0
		if s > maxScore then
			maxScore = s
		end
	end
	if maxScore <= 0 then
		return {}
	end
	local winners = {}
	for _, p in players do
		if (perPlayerScore[p] or 0) == maxScore then
			table.insert(winners, p)
		end
	end
	return winners
end

function MatchService:_endMatch(headline: string, perPlayerScore: { [Player]: number }, winners: { Player }?)
	if self._currentEnded then
		return
	end
	self._currentEnded = true

	local mapId = self._currentMapId
	if not mapId then
		return
	end

	local registered = self._maps[mapId]
	if registered then
		pcall(function()
			registered.module.stop()
		end)
	end

	self._combat:setMode(nil)

	local resolvedWinners = winners or inferWinners(self._currentPlayers, perPlayerScore)

	-- Update session stats first so the snapshot we send reflects this match.
	if self._stats then
		self._stats:recordMatchEnd(mapId, self._currentPlayers, resolvedWinners, perPlayerScore)
	end

	-- Mark the map as played for every distinct party in this match. Solo
	-- players are no-ops (no party → no restriction). Once a party hits all
	-- four maps, PartyService resets their cycle automatically.
	if self._party then
		local seen: { [any]: boolean } = {}
		for _, player in self._currentPlayers do
			local p = self._party:getPartyOf(player)
			if p and not seen[p] then
				seen[p] = true
				self._party:markPartyPlayed(player, mapId)
			end
		end
	end

	local winnerIdSet: { [number]: boolean } = {}
	for _, w in resolvedWinners do
		winnerIdSet[w.UserId] = true
	end
	local sessionSnapshot = self._stats and self._stats:getSnapshot() or {}

	-- Compute per-player results with high-score check + session leaderboard.
	for _, player in self._currentPlayers do
		self._combat:setEligible(player, false)
		local s = perPlayerScore[player] or 0
		local beat = self._score:reportScore(player, mapId, s)
		local newHigh = self._score:get(player, mapId)
		Remotes.event("MatchEnd"):FireClient(player, {
			mapId = mapId,
			headline = headline,
			yourScore = s,
			highScore = newHigh,
			beatHighScore = beat,
			youWon = winnerIdSet[player.UserId] == true,
			matchWinnerIds = (function()
				local ids = {}
				for _, w in resolvedWinners do
					table.insert(ids, w.UserId)
				end
				return ids
			end)(),
			sessionStandings = sessionSnapshot,
		})
	end

	-- Trigger the certificate screen for any player who has now played all
	-- registered maps this session (currently 3: Tower, Block Party, Feed).
	-- One-shot per player via markCertificateClaimed.
	if self._stats then
		for _, player in self._currentPlayers do
			if self._stats:hasPlayedAll(player) and not self._stats:hasClaimedCertificate(player) then
				self._stats:markCertificateClaimed(player)
				local rank, total = self._stats:getRank(player)
				local stats = self._stats:getStatsFor(player)
				Remotes.event("ChampionScreen"):FireClient(player, {
					rank = rank,
					totalPlayers = total,
					isChampion = rank == 1,
					wins = stats.wins,
					perMap = table.clone(stats.perMap),
					totalScore = stats.totalScore,
					standings = sessionSnapshot,
				})
			end
		end
	end

	-- Hold on the results screen, then drop everyone back at the hub.
	task.delay(GameConfig.MATCH_RESULTS_SECONDS, function()
		for _, player in self._currentPlayers do
			if self._hubSpawnCFrame then
				teleportToCFrame(player, self._hubSpawnCFrame)
			end
		end
		self._combat:resetMatch()
		self._currentMapId = nil
		self._currentPlayers = {}
	end)
end

return MatchService
