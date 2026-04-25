--!strict
-- Server bootstrap. Builds maps, wires services, starts hub.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Players = game:GetService("Players")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
Remotes.init()

local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local MapBuilders = ServerScriptService:WaitForChild("MapBuilders")
local HubBuilder = require(MapBuilders:WaitForChild("Hub"))
local TowerBuilder = require(MapBuilders:WaitForChild("Tower"))
local BlockPartyBuilder = require(MapBuilders:WaitForChild("BlockParty"))
local FeedBuilder = require(MapBuilders:WaitForChild("Feed"))
local BotHuntBuilder = require(MapBuilders:WaitForChild("BotHunt"))

local Services = ServerScriptService:WaitForChild("Services")
local CombatService = require(Services:WaitForChild("CombatService"))
local ScoreService = require(Services:WaitForChild("ScoreService"))
local MatchService = require(Services:WaitForChild("MatchService"))
local HubService = require(Services:WaitForChild("HubService"))

local MapsFolder = ServerScriptService:WaitForChild("Maps")
local TowerMap = require(MapsFolder:WaitForChild("Tower"))
local BlockPartyMap = require(MapsFolder:WaitForChild("BlockParty"))
local FeedMap = require(MapsFolder:WaitForChild("Feed"))
local BotHuntMap = require(MapsFolder:WaitForChild("BotHunt"))

-- Build world geometry.
local mapsFolder = Instance.new("Folder")
mapsFolder.Name = "Maps"
mapsFolder.Parent = workspace

local hubRefs = HubBuilder.build(mapsFolder)
local towerRefs = TowerBuilder.build(mapsFolder)
local blockPartyRefs = BlockPartyBuilder.build(mapsFolder)
local feedRefs = FeedBuilder.build(mapsFolder)
local botHuntRefs = BotHuntBuilder.build(mapsFolder)

-- Boot services.
local combat = CombatService.new()
local score = ScoreService.new()
local match = MatchService.new(combat, score)
match:setHubSpawn(hubRefs.spawnCFrame)
match:registerMap(Maps.TOWER, TowerMap, towerRefs)
match:registerMap(Maps.BLOCK_PARTY, BlockPartyMap, blockPartyRefs)
match:registerMap(Maps.FEED, FeedMap, feedRefs)
match:registerMap(Maps.BOT_HUNT, BotHuntMap, botHuntRefs)

local hub = HubService.new(match, hubRefs)

combat:start()
hub:start()

-- High score query: client → server.
Remotes.func("GetHighScores").OnServerInvoke = function(player)
	return score:getAll(player)
end

-- Respawn-on-request — players can request a clean respawn between matches.
Remotes.event("RequestRespawn").OnServerEvent:Connect(function(player)
	if match:isInMatch() then
		return
	end
	if player.Character then
		local hum = player.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			hum.Health = 0
		end
	end
end)

-- Drop fresh joiners at the hub spawn.
Players.PlayerAdded:Connect(function(player)
	player.CharacterAdded:Connect(function(character)
		task.wait(0.05)
		local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hrp and not match:isInMatch() then
			hrp.CFrame = hubRefs.spawnCFrame + Vector3.new(0, 4, 0)
		end
	end)
end)

print("[TOUCHGRASS] Server up.")
