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
	endMatch: (headline: string, perPlayerScore: { [Player]: number }) -> (),
}

function MatchService.new(combatService, scoreService)
	local self = setmetatable({}, MatchService)
	self._combat = combatService
	self._score = scoreService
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
		endMatch = function(headline, perPlayerScore)
			self:_endMatch(headline, perPlayerScore)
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

function MatchService:_endMatch(headline: string, perPlayerScore: { [Player]: number })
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

	-- Compute per-player results with high-score check.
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
		})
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
