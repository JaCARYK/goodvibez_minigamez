--!strict
-- HubService — manages portal queues and triggers MatchService when a queue
-- has enough players. Portals are touch zones built by the Hub builder.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local HubService = {}
HubService.__index = HubService

function HubService.new(matchService, hubRefs)
	local self = setmetatable({}, HubService)
	self._match = matchService
	self._hub = hubRefs
	self._queues = {} :: { [string]: { Player } }
	self._countdownTokens = {} :: { [string]: number } -- map -> token (so old countdowns can bail)
	for mapId, _ in Maps.META do
		self._queues[mapId] = {}
		self._countdownTokens[mapId] = 0
	end
	return self
end

local function indexOf(t: { Player }, player: Player): number?
	for i, p in t do
		if p == player then
			return i
		end
	end
	return nil
end

function HubService:start()
	-- Hook portal triggers.
	for mapId, portal in self._hub.portals do
		portal.trigger.Touched:Connect(function(part)
			local character = part:FindFirstAncestorOfClass("Model")
			if not character then
				return
			end
			local player = Players:GetPlayerFromCharacter(character)
			if player then
				self:_enqueue(player, mapId)
			end
		end)
	end

	-- Drop players from all queues when they leave.
	Players.PlayerRemoving:Connect(function(player)
		for _mapId, queue in self._queues do
			local idx = indexOf(queue, player)
			if idx then
				table.remove(queue, idx)
			end
		end
		self:_broadcastQueues()
	end)

	-- Initial broadcast so the plaque labels render right away on join.
	self:_broadcastQueues()
end

function HubService:_enqueue(player: Player, mapId: string)
	-- If the player is already in the queue for this map, do nothing.
	local queue = self._queues[mapId]
	if not queue then
		return
	end
	if indexOf(queue, player) then
		return
	end

	-- A match is already running — don't queue (we'd want a "spectate" path eventually).
	if self._match:isInMatch() then
		return
	end

	-- Remove from any other queue first (one queue at a time).
	for otherId, q in self._queues do
		if otherId ~= mapId then
			local idx = indexOf(q, player)
			if idx then
				table.remove(q, idx)
			end
		end
	end

	table.insert(queue, player)
	self:_broadcastQueues()

	-- Start (or extend) a countdown if min players reached.
	local meta = Maps.META[mapId]
	if #queue >= meta.minPlayers then
		self:_kickoffCountdown(mapId)
	end
end

function HubService:_kickoffCountdown(mapId: string)
	self._countdownTokens[mapId] += 1
	local token = self._countdownTokens[mapId]
	task.delay(GameConfig.QUEUE_COUNTDOWN_SECONDS, function()
		if self._countdownTokens[mapId] ~= token then
			return -- a newer countdown / cancel happened
		end
		if self._match:isInMatch() then
			return
		end
		local queue = self._queues[mapId]
		local meta = Maps.META[mapId]
		if not queue or #queue < meta.minPlayers then
			return
		end
		-- Snapshot players + clear the queue.
		local players = table.clone(queue)
		self._queues[mapId] = {}
		self:_broadcastQueues()
		self._match:start(mapId, players)
	end)
end

function HubService:_broadcastQueues()
	local payload = {}
	for mapId, queue in self._queues do
		local names = {}
		for _, player in queue do
			table.insert(names, player.Name)
		end
		table.insert(payload, { mapId = mapId, queued = names })
	end
	Remotes.event("PortalsUpdated"):FireAllClients(payload)
end

return HubService
