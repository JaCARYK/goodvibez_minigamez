--!strict
-- Tower gameplay — FFA. Climb past hazards, hold the TOUCH GRASS pad for 10s.
-- Score = cumulative seconds spent on the pad. First to 10s wins outright.
-- If the round timer expires first, highest pad-time wins.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Remotes = require(Shared:WaitForChild("Remotes"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local Tower = {}

local _state = {
	active = false,
	padHold = {} :: { [Player]: number },
	onPad = {} :: { [Player]: boolean },
	endsAt = 0,
	connections = {} :: { RBXScriptConnection },
	hazardThread = nil :: thread?,
	updateThread = nil :: thread?,
	ctx = nil :: any,
	players = {} :: { Player },
	winner = nil :: Player?,
}

local function disconnectAll()
	for _, c in _state.connections do
		pcall(function()
			c:Disconnect()
		end)
	end
	_state.connections = {}
end

local function spawnCommentRock(zoneCFrame: CFrame, parent: Instance)
	local rock = Instance.new("Part")
	rock.Name = "CommentRock"
	rock.Size = Vector3.new(4, 4, 4)
	-- Spread across an area ~30 studs wide.
	local jitter = Vector3.new(math.random(-15, 15), 0, math.random(-15, 15))
	rock.CFrame = zoneCFrame + jitter
	rock.Anchored = false
	rock.CanCollide = true
	rock.Material = Enum.Material.Slate
	rock.Color = Color3.fromRGB(60, 60, 80)
	rock.Massless = false
	rock.TopSurface = Enum.SurfaceType.Smooth
	rock.BottomSurface = Enum.SurfaceType.Smooth
	rock.Parent = parent

	-- Sad-comment label so you can read what's about to bonk you.
	local lines = { "MID", "L+RATIO", "FLOP", "CRINGE", "WHO ASKED", "🤓", "DIDN'T ASK" }
	local label = Instance.new("BillboardGui")
	label.Adornee = rock
	label.Size = UDim2.fromOffset(120, 60)
	label.AlwaysOnTop = true
	label.Parent = rock

	local text = Instance.new("TextLabel")
	text.BackgroundTransparency = 1
	text.Size = UDim2.fromScale(1, 1)
	text.Text = lines[math.random(1, #lines)]
	text.TextColor3 = Color3.fromRGB(255, 80, 80)
	text.TextScaled = true
	text.Font = Enum.Font.LuckiestGuy
	text.TextStrokeTransparency = 0
	text.Parent = label

	-- Damage on touch.
	local damageGuard = {} :: { [Humanoid]: boolean }
	rock.Touched:Connect(function(part)
		local model = part:FindFirstAncestorOfClass("Model")
		local hum = model and model:FindFirstChildOfClass("Humanoid")
		if hum and not damageGuard[hum] and hum.Health > 0 then
			damageGuard[hum] = true
			hum:TakeDamage(GameConfig.TOWER_HAZARD_DAMAGE)
			task.delay(0.5, function()
				damageGuard[hum] = nil
			end)
		end
	end)

	-- Cleanup.
	task.delay(8, function()
		if rock and rock.Parent then
			rock:Destroy()
		end
	end)
end

local function startHazardLoop(ctx)
	_state.hazardThread = task.spawn(function()
		while _state.active do
			task.wait(math.random(15, 25) / 10) -- 1.5s - 2.5s
			if not _state.active then
				return
			end
			local zones = ctx.mapRefs.hazardZones
			if zones and #zones > 0 then
				local zoneCF = zones[math.random(1, #zones)]
				spawnCommentRock(zoneCF, ctx.mapRefs.root)
			end
		end
	end)
end

local function findPlayerOnPad(pad: Part, player: Player): boolean
	local character = player.Character
	if not character then
		return false
	end
	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return false
	end
	local relative = hrp.Position - pad.Position
	local halfX = pad.Size.X * 0.5 + 1
	local halfZ = pad.Size.Z * 0.5 + 1
	local belowGround = relative.Y < -2
	if belowGround then
		return false
	end
	-- Player must be roughly on top of the pad (within radius + small Y range).
	local onTop = math.abs(relative.X) < halfX and math.abs(relative.Z) < halfZ and relative.Y < 8
	return onTop
end

local function startUpdateLoop(ctx)
	local pad = ctx.mapRefs.capturePad
	_state.updateThread = task.spawn(function()
		local last = os.clock()
		while _state.active do
			RunService.Heartbeat:Wait()
			local now = os.clock()
			local dt = now - last
			last = now

			-- Tick pad-hold for any player currently on it.
			local maxHold = 0
			local maxPlayer: Player? = nil
			for _, player in _state.players do
				if not player.Parent then
					continue
				end
				local on = findPlayerOnPad(pad, player)
				_state.onPad[player] = on
				if on then
					_state.padHold[player] = (_state.padHold[player] or 0) + dt
				end
				local h = _state.padHold[player] or 0
				if h > maxHold then
					maxHold = h
					maxPlayer = player
				end
			end

			-- Win check.
			if maxPlayer and maxHold >= GameConfig.TOWER_PAD_HOLD_SECONDS then
				_state.winner = maxPlayer
				_state.active = false
				ctx.endMatch(string.format("%s TOUCHED GRASS!", _state.winner.Name), _state:_perPlayerScore())
				return
			end

			-- Time check.
			if os.time() >= _state.endsAt then
				_state.active = false
				_state.winner = maxPlayer
				local headline = maxPlayer and string.format("%s SURVIVED LONGEST", maxPlayer.Name)
					or "TIME UP — NO WINNER"
				ctx.endMatch(headline, _state:_perPlayerScore())
				return
			end

			-- Periodic broadcast (every ~0.4s).
			if math.fmod(math.floor(now * 10), 4) == 0 then
				local board = {}
				for player, time in _state.padHold do
					table.insert(board, { name = player.Name, time = time })
				end
				Remotes.event("MatchUpdate"):FireAllClients({
					mapId = Maps.TOWER,
					state = {
						leaderboard = board,
						padHoldTarget = GameConfig.TOWER_PAD_HOLD_SECONDS,
						endsAt = _state.endsAt,
					},
				})
			end
		end
	end)
end

function _state:_perPlayerScore(): { [Player]: number }
	local out: { [Player]: number } = {}
	for _, player in _state.players do
		-- Score is integer-rounded seconds on pad.
		out[player] = math.floor((_state.padHold[player] or 0) * 10)
	end
	return out
end

local function wireFallCatcher(ctx)
	local catcher = ctx.mapRefs.fallCatcher
	local spawnCF = ctx.mapRefs.spawnCFrame
	local conn = catcher.Touched:Connect(function(part)
		local model = part:FindFirstAncestorOfClass("Model")
		if not model then
			return
		end
		local player = Players:GetPlayerFromCharacter(model)
		if not player or not table.find(_state.players, player) then
			return
		end
		local hrp = model:FindFirstChild("HumanoidRootPart") :: BasePart?
		if hrp then
			hrp.CFrame = spawnCF + Vector3.new(0, 4, 0)
			-- Soft penalty: take some damage on a fall.
			local hum = model:FindFirstChildOfClass("Humanoid")
			if hum then
				hum:TakeDamage(15)
			end
		end
	end)
	table.insert(_state.connections, conn)
end

function Tower.start(players: { Player }, ctx)
	_state.active = true
	_state.padHold = {}
	_state.onPad = {}
	_state.players = players
	_state.endsAt = os.time() + GameConfig.TOWER_MATCH_SECONDS
	_state.ctx = ctx
	_state.winner = nil

	for _, player in players do
		ctx.combat:setEligible(player, true)
		ctx.combat:setTeam(player, nil) -- FFA
	end

	wireFallCatcher(ctx)
	startHazardLoop(ctx)
	startUpdateLoop(ctx)

	Remotes.event("MatchStart"):FireAllClients({
		mapId = Maps.TOWER,
		title = "DOOMSCROLL TOWER",
		subtitle = "FREE-FOR-ALL · CLIMB TO TOUCH GRASS",
		theme = "DIGITAL WELLBEING",
		startingAt = os.time(),
		endsAt = _state.endsAt,
		state = {
			padHoldTarget = GameConfig.TOWER_PAD_HOLD_SECONDS,
		},
	})
end

function Tower.stop()
	_state.active = false
	disconnectAll()
	_state.padHold = {}
	_state.onPad = {}
	_state.players = {}
	_state.winner = nil
end

return Tower
