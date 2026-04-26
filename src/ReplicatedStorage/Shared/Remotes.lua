--!strict
-- Centralized RemoteEvent + RemoteFunction registry.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local EVENT_NAMES = {
	-- Hub / matchmaking
	"PortalsUpdated", -- server -> all: list of { mapId, queued }
	"MatchStart", -- server -> all: { mapId, endsAt }
	"MatchUpdate", -- server -> all: per-map state delta
	"MatchEnd", -- server -> all: results payload
	-- Combat
	"FireWeapon", -- client -> server: (originPos, direction)
	"WeaponHit", -- server -> all: visual fx { from, to, color }
	"DamageDealt", -- server -> client: feedback hit marker
	-- Block Party
	"PromptShow", -- server -> all: prompt payload
	"PromptVote", -- client -> server: (promptId, optionIndex)
	"PromptResolve", -- server -> all: (promptId, winningIndex, wasGood)
	"PromptHint", -- server -> all: bystander hint narrows options to 2 of 4
	"Reassure", -- client -> server: player presses E near FRIEND
	"ReassureFx", -- server -> all: thank-you visual + per-player feedback
	"WaveBystander", -- client -> server: player presses F near a bystander NPC
	-- Party
	"PartyInvite", -- client -> server: invite a target userId
	"PartyRespond", -- client -> server: accept/decline an invite token
	"PartyLeave", -- client -> server: leave current party
	"PartyKick", -- client -> server: leader kicks a member by userId
	"PartyUpdated", -- server -> player: snapshot { leaderId, members[], invites[] }
	"PartyToast", -- server -> player: "leader queued you for X" / kicked / etc.
	-- Party match-suggestion flow (replaces touch-to-queue)
	"RequestEnterPortal", -- client -> server: E pressed on a portal proximity prompt
	"PartySuggestion", -- server -> party members: active map suggestion + ready states
	"SuggestionRespond", -- client -> server: accept (ready) / decline a pending suggestion
	-- Session standings + finale
	"SessionStatsUpdated", -- server -> all: cross-match leaderboard snapshot
	"ChampionScreen", -- server -> player: end-of-session certificate payload
	-- Feed (paint throw + slide)
	"PaintThrow", -- client -> server: targetPos: Vector3 — request to throw paint at the world point under the camera reticle
	"PaintThrowFx", -- server -> all: { from, to, color } — render arcing paint blob VFX
	"PaintSlide", -- client -> server: () — request the slide ability (server validates cooldown + boosts WalkSpeed)
	"PaintSprint", -- client -> server: (isOn: boolean) — hold-Shift sprint state, server applies WalkSpeed boost while on
	"PaintCharges", -- server -> player: { count, max } — paint-charge UI sync
	-- Tower
	"TowerLevelUp", -- server -> player: per-floor first-entry "good job" toast
	"TowerMusicZone", -- server -> player: { zone = "tower" | "grass" } — switches Tower music on GRASS entry / fall-back
	"NotificationEngage", -- server -> player: NOTIFICATIONS banner stops the player, prompts press [E]
	"NotificationDismiss", -- client -> server: player pressed E to dismiss the active notification
	-- General client signals
	"RequestRespawn", -- client -> server (post-knockout)
}

local FUNC_NAMES = {
	"GetHighScores", -- client -> server: returns { [mapId] = score }
	"GetNearbyPlayers", -- client -> server: { { userId, name, displayName } } within hub radius
}

local Remotes = {}

local function getOrCreateFolder(): Folder
	local folder = ReplicatedStorage:FindFirstChild("Remotes")
	if folder then
		return folder :: Folder
	end
	if RunService:IsServer() then
		folder = Instance.new("Folder")
		folder.Name = "Remotes"
		folder.Parent = ReplicatedStorage
		return folder :: Folder
	end
	return ReplicatedStorage:WaitForChild("Remotes", 10) :: Folder
end

function Remotes.init()
	local folder = getOrCreateFolder()
	if not RunService:IsServer() then
		return
	end
	for _, name in EVENT_NAMES do
		if not folder:FindFirstChild(name) then
			local re = Instance.new("RemoteEvent")
			re.Name = name
			re.Parent = folder
		end
	end
	for _, name in FUNC_NAMES do
		if not folder:FindFirstChild(name) then
			local rf = Instance.new("RemoteFunction")
			rf.Name = name
			rf.Parent = folder
		end
	end
end

function Remotes.event(name: string): RemoteEvent
	local folder = getOrCreateFolder()
	return folder:WaitForChild(name, 10) :: RemoteEvent
end

function Remotes.func(name: string): RemoteFunction
	local folder = getOrCreateFolder()
	return folder:WaitForChild(name, 10) :: RemoteFunction
end

return Remotes
