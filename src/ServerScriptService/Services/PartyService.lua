--!strict
-- PartyService — friend grouping for shared queueing.
--
-- A "party" is an explicit multi-member group with one leader. Solo players
-- have no party state at all — `getMemberPlayers(p)` just returns `{p}` so
-- HubService can enqueue uniformly. Parties only exist with 2+ members; the
-- moment a party drops to 1 it disbands and the survivor goes back to solo.
--
-- Invites are leader-issued, target-acknowledged, expire after INVITE_TTL.
-- Each target can only have one pending invite at a time (newest wins).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local PartyService = {}
PartyService.__index = PartyService

local INVITE_TTL = 30
local MAX_MEMBERS = 8
local NEARBY_RADIUS = 120 -- hub plaza is on the order of ~150 studs across

type Party = {
	leaderId: number,
	memberIds: { number },
	-- Tracks which maps the party has played together this cycle. Resets once
	-- the party has cleared all four — encourages variety without permanently
	-- locking out any one game.
	playedMaps: { [string]: boolean },
}

type Invite = {
	leaderId: number,
	targetId: number,
	expiresAt: number,
}

function PartyService.new()
	local self = setmetatable({}, PartyService)
	self._partyOf = {} :: { [number]: Party } -- userId -> party (shared reference)
	self._invitesByTarget = {} :: { [number]: Invite }
	return self
end

function PartyService:start()
	Players.PlayerRemoving:Connect(function(player)
		self:_handleLeave(player.UserId)
		self._invitesByTarget[player.UserId] = nil
		-- Also drop any invites *from* the leaving player.
		for targetId, invite in self._invitesByTarget do
			if invite.leaderId == player.UserId then
				self._invitesByTarget[targetId] = nil
			end
		end
	end)

	Remotes.event("PartyInvite").OnServerEvent:Connect(function(player, targetUserId)
		if typeof(targetUserId) ~= "number" then
			return
		end
		self:invite(player, targetUserId)
	end)
	Remotes.event("PartyRespond").OnServerEvent:Connect(function(player, accept)
		if typeof(accept) ~= "boolean" then
			return
		end
		self:respond(player, accept)
	end)
	Remotes.event("PartyLeave").OnServerEvent:Connect(function(player)
		self:leave(player)
	end)
	Remotes.event("PartyKick").OnServerEvent:Connect(function(player, targetUserId)
		if typeof(targetUserId) ~= "number" then
			return
		end
		self:kick(player, targetUserId)
	end)

	Remotes.func("GetNearbyPlayers").OnServerInvoke = function(player)
		return self:_getNearbyPlayers(player)
	end
end

-- ── Public API used by HubService / MatchService ────────────────────────────

function PartyService:getMemberPlayers(player: Player): { Player }
	local party = self._partyOf[player.UserId]
	if not party then
		return { player }
	end
	local out = {}
	for _, uid in party.memberIds do
		local p = Players:GetPlayerByUserId(uid)
		if p then
			table.insert(out, p)
		end
	end
	return out
end

function PartyService:isLeader(player: Player): boolean
	local party = self._partyOf[player.UserId]
	if not party then
		return true
	end
	return party.leaderId == player.UserId
end

function PartyService:isInParty(player: Player): boolean
	return self._partyOf[player.UserId] ~= nil
end

-- Used by HubService to gate the suggestion: a party can't propose a map
-- they've already played until they cycle through the others.
function PartyService:hasPartyPlayed(player: Player, mapId: string): boolean
	local party = self._partyOf[player.UserId]
	if not party then
		return false -- solo players have no restriction
	end
	return party.playedMaps[mapId] == true
end

-- Called by MatchService at end-of-match. Marks the map for every distinct
-- party in the match. Once a party has hit all four, the cycle resets so
-- they can replay anything they want.
function PartyService:markPartyPlayed(player: Player, mapId: string)
	local party = self._partyOf[player.UserId]
	if not party then
		return
	end
	party.playedMaps[mapId] = true
	local allFour = true
	for _, mid in Maps.ALL do
		if not party.playedMaps[mid] then
			allFour = false
			break
		end
	end
	if allFour then
		party.playedMaps = {}
	end
end

-- Returns the underlying party object (or nil for solo). Used by HubService
-- to deduplicate "all parties in this match" when crediting played-maps.
function PartyService:getPartyOf(player: Player)
	return self._partyOf[player.UserId]
end

-- ── Invite / accept / leave / kick ──────────────────────────────────────────

function PartyService:invite(fromPlayer: Player, targetUserId: number)
	if fromPlayer.UserId == targetUserId then
		return
	end
	local target = Players:GetPlayerByUserId(targetUserId)
	if not target then
		return
	end
	-- Only leaders (or solo players acting as their own leader) can invite.
	local fromParty = self._partyOf[fromPlayer.UserId]
	if fromParty and fromParty.leaderId ~= fromPlayer.UserId then
		Remotes.event("PartyToast"):FireClient(fromPlayer, { kind = "NOT_LEADER" })
		return
	end
	if fromParty and #fromParty.memberIds >= MAX_MEMBERS then
		Remotes.event("PartyToast"):FireClient(fromPlayer, { kind = "PARTY_FULL" })
		return
	end
	-- Target must not already be in a party.
	if self._partyOf[targetUserId] then
		Remotes.event("PartyToast"):FireClient(fromPlayer, {
			kind = "TARGET_BUSY",
			toName = target.DisplayName,
		})
		return
	end
	self._invitesByTarget[targetUserId] = {
		leaderId = fromPlayer.UserId,
		targetId = targetUserId,
		expiresAt = os.clock() + INVITE_TTL,
	}
	Remotes.event("PartyToast"):FireClient(target, {
		kind = "INVITE",
		fromName = fromPlayer.DisplayName,
		fromUserId = fromPlayer.UserId,
		ttl = INVITE_TTL,
	})
	Remotes.event("PartyToast"):FireClient(fromPlayer, {
		kind = "INVITE_SENT",
		toName = target.DisplayName,
	})
	-- Lazy expiry: just clean up after TTL.
	task.delay(INVITE_TTL + 0.25, function()
		local inv = self._invitesByTarget[targetUserId]
		if inv and inv.expiresAt <= os.clock() then
			self._invitesByTarget[targetUserId] = nil
		end
	end)
end

function PartyService:respond(player: Player, accept: boolean)
	local invite = self._invitesByTarget[player.UserId]
	if not invite then
		return
	end
	if invite.expiresAt < os.clock() then
		self._invitesByTarget[player.UserId] = nil
		return
	end
	self._invitesByTarget[player.UserId] = nil
	local leaderUser = Players:GetPlayerByUserId(invite.leaderId)
	if not accept then
		if leaderUser then
			Remotes.event("PartyToast"):FireClient(leaderUser, {
				kind = "INVITE_DECLINED",
				fromName = player.DisplayName,
			})
		end
		return
	end
	if not leaderUser then
		return -- inviter left in the meantime
	end
	-- Already in a party (shouldn't happen given invite gating, but defensive).
	if self._partyOf[player.UserId] then
		return
	end
	-- Lazily create the party with the leader as sole member, then add the joiner.
	local party = self._partyOf[invite.leaderId]
	if not party then
		party = {
			leaderId = invite.leaderId,
			memberIds = { invite.leaderId },
			playedMaps = {},
		}
		self._partyOf[invite.leaderId] = party
	end
	if #party.memberIds >= MAX_MEMBERS then
		return
	end
	table.insert(party.memberIds, player.UserId)
	self._partyOf[player.UserId] = party
	self:_broadcastParty(party)
end

function PartyService:leave(player: Player)
	self:_handleLeave(player.UserId)
end

function PartyService:kick(leader: Player, targetUserId: number)
	local party = self._partyOf[leader.UserId]
	if not party or party.leaderId ~= leader.UserId then
		return
	end
	if targetUserId == leader.UserId then
		return
	end
	if not table.find(party.memberIds, targetUserId) then
		return
	end
	local kicked = Players:GetPlayerByUserId(targetUserId)
	if kicked then
		Remotes.event("PartyToast"):FireClient(kicked, {
			kind = "KICKED",
			fromName = leader.DisplayName,
		})
	end
	self:_handleLeave(targetUserId)
end

-- ── Internals ───────────────────────────────────────────────────────────────

function PartyService:_handleLeave(userId: number)
	local party = self._partyOf[userId]
	if not party then
		return
	end
	self._partyOf[userId] = nil
	local idx = table.find(party.memberIds, userId)
	if idx then
		table.remove(party.memberIds, idx)
	end

	-- If only one member remains, disband — a "party of 1" has no purpose.
	if #party.memberIds <= 1 then
		for _, remId in party.memberIds do
			self._partyOf[remId] = nil
			local p = Players:GetPlayerByUserId(remId)
			if p then
				self:_sendSolo(p)
			end
		end
		party.memberIds = {}
		local p = Players:GetPlayerByUserId(userId)
		if p then
			self:_sendSolo(p)
		end
		return
	end

	-- Leader left? Promote the next member.
	if party.leaderId == userId then
		party.leaderId = party.memberIds[1]
	end
	self:_broadcastParty(party)
	local departing = Players:GetPlayerByUserId(userId)
	if departing then
		self:_sendSolo(departing)
	end
end

function PartyService:_buildSnapshot(party: Party)
	local members = {}
	for _, uid in party.memberIds do
		local p = Players:GetPlayerByUserId(uid)
		table.insert(members, {
			userId = uid,
			name = p and p.Name or "?",
			displayName = p and p.DisplayName or "?",
		})
	end
	return { leaderId = party.leaderId, members = members }
end

function PartyService:_broadcastParty(party: Party)
	local snapshot = self:_buildSnapshot(party)
	for _, uid in party.memberIds do
		local p = Players:GetPlayerByUserId(uid)
		if p then
			Remotes.event("PartyUpdated"):FireClient(p, snapshot)
		end
	end
end

function PartyService:_sendSolo(player: Player)
	Remotes.event("PartyUpdated"):FireClient(player, {
		leaderId = player.UserId,
		members = {
			{ userId = player.UserId, name = player.Name, displayName = player.DisplayName },
		},
	})
end

function PartyService:_getNearbyPlayers(player: Player)
	local out = {}
	local fromCharacter = player.Character
	local fromHrp = fromCharacter and fromCharacter:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not fromHrp then
		return out
	end
	local fromPos = fromHrp.Position
	for _, p in Players:GetPlayers() do
		if p == player then
			continue
		end
		if self._partyOf[p.UserId] then
			continue
		end
		local pHrp = p.Character and (p.Character:FindFirstChild("HumanoidRootPart") :: BasePart?)
		if not pHrp then
			continue
		end
		if (pHrp.Position - fromPos).Magnitude > NEARBY_RADIUS then
			continue
		end
		table.insert(out, {
			userId = p.UserId,
			name = p.Name,
			displayName = p.DisplayName,
		})
	end
	return out
end

return PartyService
