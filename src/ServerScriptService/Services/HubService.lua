--!strict
-- HubService — portal entry, party-aware suggestion flow, kickoff into match.
--
-- Each portal carries a ProximityPrompt that fires E. Pressing E:
--   - Solo player → auto-ready → MatchService:start (3s title-card countdown).
--   - Party member → suggestion broadcast to whole party → others READY/DECLINE
--     via toast → when all ready, kickoff. Already-played-this-cycle maps are
--     blocked with a toast.
--
-- The legacy "anyone touches the same portal queues up" model is gone; with
-- proximity prompts a queue of strangers no longer makes sense. Solo demo
-- players just walk up + press E and the game starts.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local HubService = {}
HubService.__index = HubService

local SUGGESTION_TTL = 30

type Pending = {
	groupKey: number, -- party leaderId, or solo player UserId
	suggesterId: number,
	mapId: string,
	members: { Player },
	ready: { [number]: boolean },
	expiresAt: number,
	kickedOff: boolean,
}

function HubService.new(matchService, hubRefs, partyService)
	local self = setmetatable({}, HubService)
	self._match = matchService
	self._hub = hubRefs
	self._party = partyService -- optional
	self._pendings = {} :: { [number]: Pending }
	return self
end

function HubService:start()
	-- Each portal trigger gets a ProximityPrompt. The prompt's ObjectText
	-- shows the map title + the action shows ENTER, so the player gets
	-- "DOOMSCROLL TOWER · Enter [E]" without us having to render a separate UI.
	for mapId, portal in self._hub.portals do
		local meta = Maps.META[mapId]
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "EnterPrompt_" .. mapId
		prompt.ActionText = "ENTER"
		prompt.ObjectText = (meta and meta.title) or mapId
		prompt.HoldDuration = 0
		prompt.MaxActivationDistance = 14
		prompt.RequiresLineOfSight = false
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
		prompt.Style = Enum.ProximityPromptStyle.Default
		prompt.Parent = portal.trigger
		prompt.Triggered:Connect(function(player)
			self:_handleEnterRequest(player, mapId)
		end)
	end

	-- Allow the client to also fire entry through a remote (e.g. a soft-touch
	-- fallback on mobile builds without proximity prompts).
	Remotes.event("RequestEnterPortal").OnServerEvent:Connect(function(player, mapId)
		if typeof(mapId) ~= "string" then
			return
		end
		self:_handleEnterRequest(player, mapId)
	end)

	Remotes.event("SuggestionRespond").OnServerEvent:Connect(function(player, accept)
		if typeof(accept) ~= "boolean" then
			return
		end
		self:_handleSuggestionResponse(player, accept)
	end)

	Players.PlayerRemoving:Connect(function(player)
		self:_cleanupPlayer(player)
	end)

	-- Push an empty queue snapshot so legacy portal plaques start clean.
	self:_broadcastEmptyQueues()
end

-- ── Entry request (E pressed, or RequestEnterPortal fired) ──────────────────

function HubService:_handleEnterRequest(player: Player, mapId: string)
	if self._match:isInMatch() then
		return
	end
	local meta = Maps.META[mapId]
	if not meta then
		return
	end

	local groupKey: number
	local members: { Player }
	if self._party and self._party:isInParty(player) then
		local party = self._party:getPartyOf(player)
		groupKey = party.leaderId
		members = self._party:getMemberPlayers(player)
		if self._party:hasPartyPlayed(player, mapId) then
			Remotes.event("PartyToast"):FireClient(player, {
				kind = "PARTY_ALREADY_PLAYED",
				mapId = mapId,
			})
			return
		end
	else
		groupKey = player.UserId
		members = { player }
	end

	if #members > meta.maxPlayers then
		Remotes.event("PartyToast"):FireClient(player, {
			kind = "PARTY_TOO_BIG",
			mapId = mapId,
			partySize = #members,
			maxPlayers = meta.maxPlayers,
		})
		return
	end

	local existing = self._pendings[groupKey]
	if existing and not existing.kickedOff then
		if existing.mapId == mapId then
			-- Same map: this E press counts as the requester readying up.
			existing.ready[player.UserId] = true
			existing.expiresAt = os.clock() + SUGGESTION_TTL
			self:_broadcastSuggestion(existing)
			self:_maybeKickoff(existing)
			return
		else
			-- Different map: throw the old suggestion out and start fresh.
			self:_cancelPending(groupKey, "REPLACED")
		end
	end

	local pending: Pending = {
		groupKey = groupKey,
		suggesterId = player.UserId,
		mapId = mapId,
		members = members,
		ready = { [player.UserId] = true },
		expiresAt = os.clock() + SUGGESTION_TTL,
		kickedOff = false,
	}
	self._pendings[groupKey] = pending
	self:_broadcastSuggestion(pending)
	self:_maybeKickoff(pending)

	-- Lazy expiry — if no one acted in time, drop the suggestion.
	task.delay(SUGGESTION_TTL + 0.5, function()
		local p = self._pendings[groupKey]
		if p == pending and not p.kickedOff and p.expiresAt <= os.clock() then
			self:_cancelPending(groupKey, "EXPIRED")
		end
	end)
end

function HubService:_handleSuggestionResponse(player: Player, accept: boolean)
	local groupKey, pending = self:_findPendingForPlayer(player)
	if not pending or not groupKey then
		return
	end
	if pending.kickedOff then
		return
	end
	if not accept then
		self:_cancelPending(groupKey, "DECLINED", player)
		return
	end
	pending.ready[player.UserId] = true
	self:_broadcastSuggestion(pending)
	self:_maybeKickoff(pending)
end

function HubService:_findPendingForPlayer(player: Player): (number?, Pending?)
	for groupKey, p in self._pendings do
		for _, m in p.members do
			if m == player then
				return groupKey, p
			end
		end
	end
	return nil, nil
end

function HubService:_maybeKickoff(pending: Pending)
	if pending.kickedOff then
		return
	end
	for _, m in pending.members do
		if not pending.ready[m.UserId] then
			return -- still waiting on someone
		end
	end
	-- All members ready. Hand off to MatchService — its own 3s "starting in"
	-- title card serves as the countdown, so we don't double up here.
	pending.kickedOff = true
	self._pendings[pending.groupKey] = nil

	local actual = {}
	for _, m in pending.members do
		if m.Parent then
			table.insert(actual, m)
		end
	end
	local meta = Maps.META[pending.mapId]
	if #actual < (meta.minPlayers or 1) then
		for _, m in actual do
			Remotes.event("PartyToast"):FireClient(m, {
				kind = "NOT_ENOUGH_PLAYERS",
				mapId = pending.mapId,
			})
		end
		return
	end
	self._match:start(pending.mapId, actual)
end

function HubService:_cancelPending(groupKey: number, reason: string, by: Player?)
	local p = self._pendings[groupKey]
	if not p then
		return
	end
	self._pendings[groupKey] = nil
	for _, m in p.members do
		Remotes.event("PartySuggestion"):FireClient(m, {
			cancelled = true,
			reason = reason,
			byName = by and by.DisplayName or nil,
			mapId = p.mapId,
		})
	end
end

function HubService:_broadcastSuggestion(pending: Pending)
	-- Solo players don't need the suggestion modal — they auto-ready and
	-- MatchService's title-card countdown is the only UI they need.
	if #pending.members <= 1 then
		return
	end
	local membersOut = {}
	for _, m in pending.members do
		table.insert(membersOut, {
			userId = m.UserId,
			displayName = m.DisplayName,
			ready = pending.ready[m.UserId] == true,
		})
	end
	local payload = {
		mapId = pending.mapId,
		suggesterId = pending.suggesterId,
		members = membersOut,
		expiresAt = pending.expiresAt,
	}
	for _, m in pending.members do
		Remotes.event("PartySuggestion"):FireClient(m, payload)
	end
end

function HubService:_cleanupPlayer(player: Player)
	for groupKey, p in self._pendings do
		if table.find(p.members, player) then
			self:_cancelPending(groupKey, "MEMBER_LEFT", player)
		end
	end
end

function HubService:_broadcastEmptyQueues()
	-- Legacy plaque-update payload — proximity prompts replaced live queues,
	-- but the existing portal labels still expect a payload at boot.
	local payload = {}
	for mapId, _ in Maps.META do
		table.insert(payload, { mapId = mapId, queued = {} })
	end
	Remotes.event("PortalsUpdated"):FireAllClients(payload)
end

return HubService
