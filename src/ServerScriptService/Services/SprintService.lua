--!strict
-- SprintService — server-authoritative WalkSpeed for the universal Shift-sprint
-- and Feed's Q-slide. One module owns every WalkSpeed write so the two effects
-- compose cleanly: slide briefly overrides sprint, sprint resumes when slide
-- expires, default speed comes back when neither is active.
--
-- Sprint is universal (hub + every map). Slide is Feed-only and applied via
-- SprintService.slideBoost(player, duration), which token-versions the override
-- so chained slides don't snap each other back early.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))

local DEFAULT_WALK_SPEED = 16
local SPRINT_SPEED = 24
local SLIDE_SPEED = 30

local SprintService = {}
SprintService.DEFAULT_WALK_SPEED = DEFAULT_WALK_SPEED
SprintService.SPRINT_SPEED = SPRINT_SPEED
SprintService.SLIDE_SPEED = SLIDE_SPEED

local _sprinting: { [Player]: boolean } = {}
-- Non-nil token = currently mid-slide. The token bumps on every slideBoost so
-- only the matching delayed restore actually clears the override.
local _slideTokens: { [Player]: number } = {}

local function effectiveSpeed(player: Player): number
	if _slideTokens[player] then
		return SLIDE_SPEED
	end
	if _sprinting[player] then
		return SPRINT_SPEED
	end
	return DEFAULT_WALK_SPEED
end

local function apply(player: Player)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health > 0 then
		hum.WalkSpeed = effectiveSpeed(player)
	end
end

function SprintService.setSprinting(player: Player, isOn: boolean)
	if isOn then
		_sprinting[player] = true
	else
		_sprinting[player] = nil
	end
	apply(player)
end

-- Public: temporarily bump WalkSpeed to SLIDE_SPEED for `duration` seconds.
-- Call from the slide handler in Feed; restoration respects current sprint hold.
function SprintService.slideBoost(player: Player, duration: number)
	local token = (_slideTokens[player] or 0) + 1
	_slideTokens[player] = token
	apply(player)
	task.delay(duration, function()
		if _slideTokens[player] == token then
			_slideTokens[player] = nil
			apply(player)
		end
	end)
end

-- Hard reset of the slide override (Feed.stop calls this on every active
-- player so nobody walks out of the match still sliding).
function SprintService.clearSlide(player: Player)
	if _slideTokens[player] == nil then
		return
	end
	_slideTokens[player] = nil
	apply(player)
end

function SprintService.isSprinting(player: Player): boolean
	return _sprinting[player] == true
end

function SprintService.start()
	Remotes.event("PaintSprint").OnServerEvent:Connect(function(player, isOn)
		SprintService.setSprinting(player, isOn == true)
	end)

	local function onCharacter(player: Player, character: Model)
		-- Slide override never survives a respawn; sprint hold does (the client
		-- re-fires when shift state changes, so any drift self-corrects).
		_slideTokens[player] = nil
		local hum = character:WaitForChild("Humanoid", 5) :: Humanoid?
		if hum then
			hum.WalkSpeed = effectiveSpeed(player)
		end
	end

	local function bind(player: Player)
		player.CharacterAdded:Connect(function(character)
			onCharacter(player, character)
		end)
		if player.Character then
			task.spawn(onCharacter, player, player.Character)
		end
	end

	Players.PlayerAdded:Connect(bind)
	for _, p in Players:GetPlayers() do
		bind(p)
	end

	Players.PlayerRemoving:Connect(function(player)
		_sprinting[player] = nil
		_slideTokens[player] = nil
	end)
end

return SprintService
