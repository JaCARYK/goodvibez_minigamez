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
	-- Bot Hunt
	"BotHuntEvent", -- server -> client: phase / challenge / reveal envelopes
	"BotHuntAction", -- client -> server: pick / vote envelopes
	-- General client signals
	"RequestRespawn", -- client -> server (post-knockout)
}

local FUNC_NAMES = {
	"GetHighScores", -- client -> server: returns { [mapId] = score }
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
