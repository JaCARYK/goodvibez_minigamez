--!strict
-- Server bootstrap. Builds maps, wires services, starts hub.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
Remotes.init()

local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local SkyLoader = require(ServerScriptService:WaitForChild("SkyLoader"))
SkyLoader.apply()

local MapBuilders = ServerScriptService:WaitForChild("MapBuilders")
local HubBuilder = require(MapBuilders:WaitForChild("Hub"))
local TowerBuilder = require(MapBuilders:WaitForChild("Tower"))
local BlockPartyBuilder = require(MapBuilders:WaitForChild("BlockParty"))
local FeedBuilder = require(MapBuilders:WaitForChild("Feed"))

local Services = ServerScriptService:WaitForChild("Services")
local CombatService = require(Services:WaitForChild("CombatService"))
local ScoreService = require(Services:WaitForChild("ScoreService"))
local SessionStatsService = require(Services:WaitForChild("SessionStatsService"))
local PartyService = require(Services:WaitForChild("PartyService"))
local MatchService = require(Services:WaitForChild("MatchService"))
local HubService = require(Services:WaitForChild("HubService"))
local SprintService = require(Services:WaitForChild("SprintService"))

local MapsFolder = ServerScriptService:WaitForChild("Maps")
local CharacterFactory = require(MapsFolder:WaitForChild("CharacterFactory"))
local TowerMap = require(MapsFolder:WaitForChild("Tower"))
local BlockPartyMap = require(MapsFolder:WaitForChild("BlockParty"))
local FeedMap = require(MapsFolder:WaitForChild("Feed"))

-- Warm the asset cache for catalog NPCs (FRIEND + bully). Safe to fail —
-- CharacterFactory falls back to procedural models if LoadAsset is blocked.
task.spawn(CharacterFactory.preload)

-- Build world geometry.
local mapsFolder = Instance.new("Folder")
mapsFolder.Name = "Maps"
mapsFolder.Parent = workspace

local hubRefs = HubBuilder.build(mapsFolder)
local towerRefs = TowerBuilder.build(mapsFolder)
local blockPartyRefs = BlockPartyBuilder.build(mapsFolder)
local feedRefs = FeedBuilder.build(mapsFolder)

-- Boot services.
local combat = CombatService.new()
local score = ScoreService.new()
local stats = SessionStatsService.new()
local party = PartyService.new()
local match = MatchService.new(combat, score, stats, party)
match:setHubSpawn(hubRefs.spawnCFrame)
match:registerMap(Maps.TOWER, TowerMap, towerRefs)
match:registerMap(Maps.BLOCK_PARTY, BlockPartyMap, blockPartyRefs)
match:registerMap(Maps.FEED, FeedMap, feedRefs)

local hub = HubService.new(match, hubRefs, party)

combat:start()
stats:start()
party:start()
hub:start()
SprintService.start()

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

-- Custom run animation applied to every spawned character. The default
-- Roblox Animate script connects a property-changed listener to each of
-- its Animation children (run.RunAnim, walk.WalkAnim, etc.) so simply
-- overwriting the AnimationId triggers the script to reload that track —
-- no script restart needed. Same code path covers both R6 and R15 since
-- the Animate folder structure is identical between them.
local CUSTOM_RUN_ANIM_ID = "rbxassetid://81674861998484"

local function overrideRunAnimation(character: Model)
	local animate = character:WaitForChild("Animate", 5)
	if not animate then
		return
	end
	local function setAnim(folderName: string, animName: string)
		local folder = animate:FindFirstChild(folderName)
		if not folder then
			return
		end
		local anim = folder:FindFirstChild(animName)
		if anim and anim:IsA("Animation") then
			anim.AnimationId = CUSTOM_RUN_ANIM_ID
		end
	end
	setAnim("run", "RunAnim")
	setAnim("walk", "WalkAnim")
end

-- Drop fresh joiners at the hub spawn. Use the spawnCFrame as-is — Hub already
-- accounts for a safe height above the plaza surface.
local function bindCharacter(player: Player, character: Model)
	overrideRunAnimation(character)
	task.wait(0.05)
	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if hrp and not match:isInMatch() then
		hrp.CFrame = hubRefs.spawnCFrame
	end
end

Players.PlayerAdded:Connect(function(player)
	player.CharacterAdded:Connect(function(character)
		bindCharacter(player, character)
	end)
	if player.Character then
		bindCharacter(player, player.Character)
	end
end)
-- Catch a player who joined before the script wired up.
for _, player in Players:GetPlayers() do
	player.CharacterAdded:Connect(function(character)
		bindCharacter(player, character)
	end)
	if player.Character then
		bindCharacter(player, player.Character)
	end
end

-- ── Admin commands ─────────────────────────────────────────────────────────
-- Demo presenter needs to fast-forward through matches without waiting out
-- their full duration, refill paint, teleport-to-pad, and force the cert
-- screen. Three independent admin checks (any one passes = admin):
--
--   1. Studio always grants admin — convenient for local Test → Local Server.
--   2. Live place: when game is User-owned, the creator joining as themselves
--      gets admin. This is the standard publish-to-my-account path.
--   3. Hardcoded ADMIN_USER_IDS list — backup that survives even if the place
--      is later transferred to a Group, or if I want to grant admin to a
--      friend without re-publishing. To use: paste your Roblox UserId (an
--      integer, NOT your username) into the table. Get it from
--      roblox.com/users/<id>/profile.
local ADMIN_USER_IDS: { [number]: boolean } = {
	-- [123456789] = true,  -- jacobkadari (paste UserId here)
}

local function isAdmin(player: Player): boolean
	if RunService:IsStudio() then
		return true
	end
	if ADMIN_USER_IDS[player.UserId] then
		return true
	end
	if game.CreatorType == Enum.CreatorType.User and player.UserId == game.CreatorId then
		return true
	end
	return false
end

-- Send a short status line back to the issuing player. Reuses the existing
-- PartyToast event (client-side handler renders any "ADMIN"-kind payload as
-- a regular text toast) so this needs no new RemoteEvent wiring.
local function adminReply(player: Player, msg: string)
	pcall(function()
		Remotes.event("PartyToast"):FireClient(player, {
			kind = "ADMIN",
			text = msg,
		})
	end)
	-- Mirror to server console so I can also read the response in Studio output.
	print(string.format("[ADMIN/%s] %s", player.Name, msg))
end

local function fireCertificateFor(player: Player)
	if not stats then
		adminReply(player, "/cert: SessionStatsService unavailable")
		return
	end
	-- Don't double-fire if the cert was already auto-issued this session.
	stats:markCertificateClaimed(player)
	local rank, total = stats:getRank(player)
	local s = stats:getStatsFor(player)
	Remotes.event("ChampionScreen"):FireClient(player, {
		rank = rank,
		totalPlayers = total,
		isChampion = (rank == 1),
		wins = s.wins,
		perMap = table.clone(s.perMap),
		totalScore = s.totalScore,
		standings = stats:getSnapshot(),
	})
	adminReply(player, "/cert: certificate fired")
end

local function teleportToTouchGrass(player: Player)
	if match:currentMapId() ~= Maps.TOWER then
		adminReply(player, "/grass: only works inside DOOMSCROLL TOWER")
		return
	end
	local pad = towerRefs and towerRefs.capturePad
	if not pad then
		adminReply(player, "/grass: pad ref missing")
		return
	end
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		adminReply(player, "/grass: no character")
		return
	end
	hrp.CFrame = CFrame.new(pad.Position + Vector3.new(0, 4, 0))
	adminReply(player, "/grass: teleported — hold for 10s to win")
end

local function refillPaintCharges(player: Player)
	if match:currentMapId() ~= Maps.FEED then
		adminReply(player, "/charges: only works inside THE FEED")
		return
	end
	if not FeedMap.adminGiveCharges then
		adminReply(player, "/charges: hook missing on Feed module")
		return
	end
	local ok = FeedMap.adminGiveCharges(player)
	adminReply(player, ok and "/charges: refilled to max" or "/charges: not in active match")
end

-- Start a specific map immediately with every player currently online,
-- bypassing the portal queue + party-suggestion flow. Used for rapid
-- demo switching between games without walking to portals each time.
local function adminStartMap(player: Player, mapId: string)
	local label = (Maps.META[mapId] and Maps.META[mapId].title) or mapId
	if match:isInMatch() then
		adminReply(
			player,
			string.format("/%s: a match is already running — type /end or /win first", string.lower(label))
		)
		return
	end
	local allPlayers = Players:GetPlayers()
	if #allPlayers == 0 then
		adminReply(player, string.format("/%s: no players online", string.lower(label)))
		return
	end
	match:start(mapId, allPlayers)
	adminReply(player, string.format("starting %s with %d player(s)", label, #allPlayers))
end

local HELP_TEXT = table.concat({
	"ADMIN COMMANDS",
	"/end · /skip — force-end current match",
	"/win — force-end + credit YOU as winner",
	"/tower · /bp · /feed — instantly start that map (skip portal queue)",
	"/grass — Tower: teleport to TOUCH GRASS pad",
	"/charges — Feed: refill paint to max",
	"/cert — force the certificate screen",
	"/help — show this list",
}, "\n")

local function handleChat(player: Player, msg: string)
	if not isAdmin(player) then
		return
	end
	local cmd = string.lower(string.match(msg, "^/%S+") or "")
	if cmd == "" then
		return
	end
	if cmd == "/end" or cmd == "/forceend" or cmd == "/skip" then
		match:forceEnd("MATCH CUT EARLY")
		adminReply(player, "/end: match force-ended")
	elseif cmd == "/win" then
		local ok = match:forceEndWithWinner(player, "DEMO WIN")
		adminReply(player, ok and "/win: match ended, you got the W" or "/win: no active match")
	elseif cmd == "/tower" or cmd == "/doomscroll" then
		adminStartMap(player, Maps.TOWER)
	elseif cmd == "/bp" or cmd == "/blockparty" or cmd == "/block" then
		adminStartMap(player, Maps.BLOCK_PARTY)
	elseif cmd == "/feed" or cmd == "/thefeed" then
		adminStartMap(player, Maps.FEED)
	elseif cmd == "/grass" or cmd == "/touchgrass" then
		teleportToTouchGrass(player)
	elseif cmd == "/charges" or cmd == "/paint" then
		refillPaintCharges(player)
	elseif cmd == "/cert" or cmd == "/certificate" then
		fireCertificateFor(player)
	elseif cmd == "/help" or cmd == "/admin" or cmd == "/commands" then
		adminReply(player, HELP_TEXT)
	end
end

Players.PlayerAdded:Connect(function(player)
	player.Chatted:Connect(function(msg)
		handleChat(player, msg)
	end)
end)
for _, p in Players:GetPlayers() do
	p.Chatted:Connect(function(msg)
		handleChat(p, msg)
	end)
end

print("[GOOD VIBEZ] Server up.")
