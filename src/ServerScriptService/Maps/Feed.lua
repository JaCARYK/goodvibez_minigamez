--!strict
-- THE FEED gameplay — Splatoon-style team paint territory.
-- Two teams (TRUTH cyan, HYPE magenta) paint floor tiles by shooting them.
-- HYPE paint fades after 25s — rumors die out. TRUTH paint is permanent.
-- After 4 minutes, the team with more painted tiles wins.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local Feed = {
	matchSeconds = GameConfig.FEED_MATCH_SECONDS,
}

local TRUTH_COLOR = Color3.fromRGB(80, 200, 255)
local HYPE_COLOR = Color3.fromRGB(255, 90, 200)
local NEUTRAL_COLOR = Color3.fromRGB(245, 240, 230)

local _state: any = nil

local function defaultState()
	return {
		active = false,
		ctx = nil :: any,
		players = {} :: { Player },
		teamsOf = {} :: { [Player]: string },
		paintsBy = {} :: { [Player]: number },
		endsAt = 0,
		matchEnded = false,
		updateThread = nil :: thread?,
		fadeThread = nil :: thread?,
	}
end

local function teamColor(team: string?): Color3
	if team == "TRUTH" then
		return TRUTH_COLOR
	elseif team == "HYPE" then
		return HYPE_COLOR
	end
	return NEUTRAL_COLOR
end

local function assignTeams(players: { Player }): { [Player]: string }
	local out = {}
	-- Round-robin assignment so the splits are even at any roster size.
	for i, player in players do
		if i % 2 == 1 then
			out[player] = "TRUTH"
		else
			out[player] = "HYPE"
		end
	end
	return out
end

local function paintTile(tile: Part, team: string)
	tile:SetAttribute("Team", team)
	tile:SetAttribute("LastPaintedAt", os.time())
	tile.Color = teamColor(team)
	tile.Material = Enum.Material.Neon
end

local function unpaintTile(tile: Part)
	tile:SetAttribute("Team", "Neutral")
	tile:SetAttribute("LastPaintedAt", 0)
	tile.Color = NEUTRAL_COLOR
	tile.Material = Enum.Material.SmoothPlastic
end

local function tallyTiles(tiles: { Part }): (number, number, number)
	local truth, hype, neutral = 0, 0, 0
	for _, tile in tiles do
		local team = tile:GetAttribute("Team")
		if team == "TRUTH" then
			truth += 1
		elseif team == "HYPE" then
			hype += 1
		else
			neutral += 1
		end
	end
	return truth, hype, neutral
end

local function startFadeLoop(ctx)
	_state.fadeThread = task.spawn(function()
		while _state.active do
			task.wait(0.5)
			if not _state.active then
				return
			end
			local now = os.time()
			for _, tile in ctx.mapRefs.tiles do
				local team = tile:GetAttribute("Team")
				if team == "HYPE" then
					local paintedAt = tile:GetAttribute("LastPaintedAt") or 0
					if now - paintedAt >= GameConfig.FEED_HYPE_PAINT_FADE_SECONDS then
						unpaintTile(tile)
					end
				end
			end
		end
	end)
end

local function startUpdateLoop(ctx)
	_state.updateThread = task.spawn(function()
		while _state.active do
			task.wait(0.4)
			if not _state.active then
				return
			end
			local now = os.time()
			local truth, hype, neutral = tallyTiles(ctx.mapRefs.tiles)
			local total = truth + hype + neutral
			Remotes.event("MatchUpdate"):FireAllClients({
				mapId = Maps.FEED,
				state = {
					truth = truth,
					hype = hype,
					neutral = neutral,
					total = total,
					endsAt = _state.endsAt,
				},
			})

			if now >= _state.endsAt and not _state.matchEnded then
				_state.matchEnded = true
				_state.active = false
				local headline
				if truth > hype then
					headline = string.format("TRUTH WINS · %d%% TILES HELD", math.floor(truth / total * 100))
				elseif hype > truth then
					headline = string.format("HYPE WINS · %d%% TILES HELD", math.floor(hype / total * 100))
				else
					headline = "DEAD HEAT"
				end

				-- Per-player score = paintsCount × winning multiplier.
				local perPlayer: { [Player]: number } = {}
				for _, player in _state.players do
					local team = _state.teamsOf[player]
					local mult = 1
					if (team == "TRUTH" and truth > hype) or (team == "HYPE" and hype > truth) then
						mult = 2
					end
					perPlayer[player] = math.floor((_state.paintsBy[player] or 0) * mult)
				end
				ctx.endMatch(headline, perPlayer)
				return
			end
		end
	end)
end

local function onShooterHit(player: Player, hitInstance: Instance?, _hitPos: Vector3, team: string?)
	if not hitInstance then
		return
	end
	-- Only paint if the hit was a paintable tile.
	if not hitInstance:IsA("BasePart") then
		return
	end
	if not hitInstance:GetAttribute("Paintable") then
		return
	end
	if team ~= "TRUTH" and team ~= "HYPE" then
		return
	end
	local prevTeam = hitInstance:GetAttribute("Team")
	paintTile(hitInstance :: Part, team)
	-- Count this paint for the shooter (only for net-new claims to keep scores meaningful).
	if prevTeam ~= team then
		_state.paintsBy[player] = (_state.paintsBy[player] or 0) + 1
	end
end

function Feed.start(players: { Player }, ctx)
	_state = defaultState()
	_state.active = true
	_state.ctx = ctx
	_state.players = players
	_state.endsAt = os.time() + GameConfig.FEED_MATCH_SECONDS
	_state.teamsOf = assignTeams(players)

	-- Reset all tiles back to neutral.
	for _, tile in ctx.mapRefs.tiles do
		unpaintTile(tile)
	end

	-- Place each player at their team spawn + tag the team server-side.
	for _, player in players do
		local team = _state.teamsOf[player]
		ctx.combat:setTeam(player, team)
		ctx.combat:setEligible(player, true)
		_state.paintsBy[player] = 0
		local spawnCF = team == "TRUTH" and ctx.mapRefs.truthSpawnCFrame or ctx.mapRefs.hypeSpawnCFrame
		if player.Character then
			local hrp = player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
			if hrp then
				hrp.CFrame = spawnCF + Vector3.new(0, 4, 0)
			end
		end
	end

	-- Hook combat fires for paint logic.
	ctx.combat:setOnFireHandler(onShooterHit)

	startFadeLoop(ctx)
	startUpdateLoop(ctx)
end

function Feed.stop()
	if not _state then
		return
	end
	_state.active = false
	if _state.ctx and _state.ctx.combat then
		_state.ctx.combat:setOnFireHandler(nil)
	end
	_state = nil
end

return Feed
