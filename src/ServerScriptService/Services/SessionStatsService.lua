--!strict
-- SessionStatsService — server-memory tally of per-player wins this session.
--
-- A "session" is the lifetime of this server instance. Stats persist if a
-- player leaves and rejoins (keyed by UserId) but reset on server restart —
-- which matches the user's framing that "the leaderboard shows wins this
-- session" rather than all-time.
--
-- Tracks: wins (overall), perMap wins, mapsPlayed set (drives the certificate
-- unlock), totalScore (tiebreaker), certificateClaimed (so we don't show the
-- finale screen twice).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local SessionStatsService = {}
SessionStatsService.__index = SessionStatsService

type Stats = {
	userId: number,
	name: string,
	displayName: string,
	wins: number,
	perMap: { [string]: number },
	mapsPlayed: { [string]: boolean },
	totalScore: number,
	certificateClaimed: boolean,
	certifiedRank: number, -- rank locked in at the moment of certification
}

function SessionStatsService.new()
	local self = setmetatable({}, SessionStatsService)
	self._stats = {} :: { [number]: Stats }
	return self
end

function SessionStatsService:start()
	local function bind(player: Player)
		self:_ensure(player)
		Remotes.event("SessionStatsUpdated"):FireClient(player, self:getSnapshot())
		player.CharacterAdded:Connect(function(character)
			-- A certified player's star follows them through respawns.
			local s = self._stats[player.UserId]
			if s and s.certificateClaimed then
				task.wait(0.2) -- let the head spawn in
				self:_attachStar(player, s.certifiedRank == 1, character)
			end
		end)
	end

	Players.PlayerAdded:Connect(bind)
	for _, p in Players:GetPlayers() do
		bind(p)
	end
	-- Note: PlayerRemoving intentionally does NOT clear stats. The leaderboard
	-- stays stable across leaves so a rejoiner picks up where they left off.
end

function SessionStatsService:_ensure(player: Player): Stats
	local s = self._stats[player.UserId]
	if s then
		s.name = player.Name
		s.displayName = player.DisplayName
		return s
	end
	s = {
		userId = player.UserId,
		name = player.Name,
		displayName = player.DisplayName,
		wins = 0,
		perMap = {},
		mapsPlayed = {},
		totalScore = 0,
		certificateClaimed = false,
		certifiedRank = -1,
	}
	self._stats[player.UserId] = s
	return s
end

-- Mark every participant as having STARTED this map. Cert eligibility is gated
-- on this rather than on completion so a force-ended demo run still counts —
-- the user can /end mid-match without losing their progress toward the cert.
function SessionStatsService:recordMatchStart(mapId: string, participants: { Player })
	for _, p in participants do
		local s = self:_ensure(p)
		s.mapsPlayed[mapId] = true
	end
	Remotes.event("SessionStatsUpdated"):FireAllClients(self:getSnapshot())
end

-- Caller (MatchService) computes who won; we just credit it.
function SessionStatsService:recordMatchEnd(
	mapId: string,
	participants: { Player },
	winners: { Player },
	scores: { [Player]: number }
)
	for _, p in participants do
		local s = self:_ensure(p)
		s.mapsPlayed[mapId] = true
		s.totalScore += scores[p] or 0
	end
	for _, w in winners do
		local s = self:_ensure(w)
		s.wins += 1
		s.perMap[mapId] = (s.perMap[mapId] or 0) + 1
	end
	Remotes.event("SessionStatsUpdated"):FireAllClients(self:getSnapshot())
end

function SessionStatsService:hasPlayedAll(player: Player): boolean
	local s = self._stats[player.UserId]
	if not s then
		return false
	end
	for _, mapId in Maps.ALL do
		if not s.mapsPlayed[mapId] then
			return false
		end
	end
	return true
end

function SessionStatsService:hasClaimedCertificate(player: Player): boolean
	local s = self._stats[player.UserId]
	if not s then
		return false
	end
	return s.certificateClaimed
end

function SessionStatsService:markCertificateClaimed(player: Player)
	local s = self:_ensure(player)
	if s.certificateClaimed then
		return
	end
	s.certificateClaimed = true
	-- Lock in rank-at-cert-time so the star color is stable for the rest of
	-- the session — climbing the standings later doesn't upgrade silver to gold.
	local rank = self:getRank(player)
	s.certifiedRank = rank
	self:_attachStar(player, rank == 1)
end

function SessionStatsService:_attachStar(player: Player, isChampion: boolean, character: Model?)
	local char = character or player.Character
	if not char then
		return
	end
	local head = char:FindFirstChild("Head") :: BasePart?
	if not head then
		return
	end
	local existing = head:FindFirstChild("ChampionStar")
	if existing then
		existing:Destroy()
	end

	local bb = Instance.new("BillboardGui")
	bb.Name = "ChampionStar"
	bb.Size = UDim2.fromOffset(80, 80)
	bb.StudsOffset = Vector3.new(0, 3.4, 0)
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.MaxDistance = 250
	bb.Parent = head

	local color = isChampion and Color3.fromRGB(255, 220, 80) or Color3.fromRGB(220, 220, 235)

	-- Glow halo behind the star — a second, larger label with reduced alpha.
	local halo = Instance.new("TextLabel")
	halo.BackgroundTransparency = 1
	halo.Size = UDim2.fromScale(1.4, 1.4)
	halo.AnchorPoint = Vector2.new(0.5, 0.5)
	halo.Position = UDim2.fromScale(0.5, 0.5)
	halo.Text = "★"
	halo.TextColor3 = color
	halo.TextTransparency = 0.7
	halo.TextScaled = true
	halo.Font = Enum.Font.LuckiestGuy
	halo.Parent = bb

	local star = Instance.new("TextLabel")
	star.BackgroundTransparency = 1
	star.Size = UDim2.fromScale(1, 1)
	star.AnchorPoint = Vector2.new(0.5, 0.5)
	star.Position = UDim2.fromScale(0.5, 0.5)
	star.Text = "★"
	star.TextColor3 = color
	star.TextScaled = true
	star.Font = Enum.Font.LuckiestGuy
	star.TextStrokeTransparency = 0
	star.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	star.Parent = bb
end

function SessionStatsService:getSnapshot()
	local out = {}
	for _, s in self._stats do
		table.insert(out, {
			userId = s.userId,
			name = s.name,
			displayName = s.displayName,
			wins = s.wins,
			perMap = table.clone(s.perMap),
			mapsPlayed = table.clone(s.mapsPlayed),
			totalScore = s.totalScore,
		})
	end
	-- Sort by wins desc, then totalScore desc as tiebreaker.
	table.sort(out, function(a, b)
		if a.wins ~= b.wins then
			return a.wins > b.wins
		end
		return a.totalScore > b.totalScore
	end)
	return out
end

function SessionStatsService:getStatsFor(player: Player): Stats
	return self:_ensure(player)
end

function SessionStatsService:getRank(player: Player): (number, number)
	local snap = self:getSnapshot()
	for i, entry in snap do
		if entry.userId == player.UserId then
			return i, #snap
		end
	end
	return -1, #snap
end

return SessionStatsService
