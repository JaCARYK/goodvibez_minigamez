--!strict
-- PaintController — THE FEED's paint-throw + slide ability handler, plus the
-- universal sprint (sprint binds for the whole session; the throw + slide
-- gates only open when self._enabled is on, i.e. inside Feed).
--
-- Input is wired through ContextActionService so the mobile auto-built touch
-- buttons (THROW / SLIDE / SPRINT) appear automatically alongside the desktop
-- key bindings — one binding handles both platforms.
--
-- Sprint behaviour is platform-aware: on a keyboard device Shift is hold
-- (release to stop), on touch the SPRINT button is tap-to-toggle (a second
-- tap stops). The check is per-press via the InputObject's UserInputType, so
-- hybrid devices (laptop with touch) still feel native to whichever input
-- the player actually used.
--
-- Desktop: LMB throws, Q slides, Shift held = sprint.
-- Mobile: THROW / SLIDE / SPRINT touch buttons (auto-laid-out bottom-right).
--
-- The R6 throw + slide animations are used for every rig — the R15 takes
-- looked broken and the rig-detection branch was unreliable, so it's gone.
--
-- The server is authoritative for charges, painting, and slide cooldown; this
-- controller just plays animations, sends intent, and renders the projectile
-- arc when PaintThrowFx events come in (for the local player + everyone else).

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local FeedAnimations = require(Shared:WaitForChild("Constants"):WaitForChild("FeedAnimations"))

local PaintController = {}
PaintController.__index = PaintController

local localPlayer = Players.LocalPlayer

local THROW_RANGE = 80 -- match server PAINT_THROW_RANGE
local THROW_COOLDOWN = 0.4 -- mirror server-side cooldown for client gating
local SLIDE_COOLDOWN = 2.5 -- mirror server-side cooldown for client gating
local SLIDE_DURATION = 0.7 -- mirror server SLIDE_DURATION so the anim stops with the speed boost
local PROJECTILE_FLIGHT_TIME = 0.45
local SPLAT_FADE_TIME = 1.5

-- ContextActionService action names. Sprint is bound for the whole session;
-- throw / slide are bound only while in a Feed match so the mobile touch
-- buttons appear and disappear with the gameplay state.
local SPRINT_ACTION = "PaintSprint"
local THROW_ACTION = "PaintThrow"
local SLIDE_ACTION = "PaintSlide"

-- Build an Animation instance and load it onto the supplied Animator.
-- Returns the track on success, nil on failure. Looped is forced to false
-- because if the asset was uploaded with the loop flag set the track plays
-- forever and the character gets stuck in pose (we hit this with the slide
-- asset). Action4 is the highest non-internal priority so the default
-- Animate script's Idle / Walk / Run can't override our throw or slide.
local function loadTrack(animator: Animator, animId: string): AnimationTrack?
	local ok, result = pcall(function()
		local anim = Instance.new("Animation")
		anim.AnimationId = animId
		local track = animator:LoadAnimation(anim)
		track.Priority = Enum.AnimationPriority.Action4
		track.Looped = false
		return track
	end)
	if not ok then
		warn(string.format("[PaintController] LoadAnimation failed (%s): %s", animId, tostring(result)))
		return nil
	end
	return result :: AnimationTrack
end

function PaintController.new(hud)
	local self = setmetatable({}, PaintController)
	self._hud = hud
	self._enabled = false
	self._lastThrow = 0
	self._lastSlide = 0
	self._charges = 0
	self._maxCharges = 3
	-- Per-character tracks, refreshed on CharacterAdded.
	self._tracks = { throw = nil :: AnimationTrack?, slide = nil :: AnimationTrack? }
	self._character = nil :: Model?
	-- Sprint is hold-state: track locally so we don't re-spam the server with
	-- the same on/off value, and so we can force-stop on disable.
	self._sprintActive = false
	return self
end

function PaintController:start()
	-- Sprint binds once for the session — universal across hub + every map.
	-- Throw + slide are bound on demand by setEnabled when entering a Feed
	-- match so the touch buttons only appear when they actually do something.
	ContextActionService:BindAction(
		SPRINT_ACTION,
		function(_, state, inputObj)
			self:_handleSprintAction(state, inputObj)
			-- Pass-through so this binding doesn't swallow the input from
			-- anything else listening to Shift (camera, etc).
			return Enum.ContextActionResult.Pass
		end,
		true, -- createTouchButton
		Enum.KeyCode.LeftShift,
		Enum.KeyCode.RightShift
	)
	ContextActionService:SetTitle(SPRINT_ACTION, "SPRINT")

	-- Keep tracks loaded against the current character. Same R6 takes for
	-- every rig — see file header.
	local function bindCharacter(character: Model)
		self._character = character
		self._tracks = { throw = nil, slide = nil }
		local hum = character:WaitForChild("Humanoid", 5) :: Humanoid?
		if not hum then
			return
		end
		local animator = hum:FindFirstChildOfClass("Animator") or hum:WaitForChild("Animator", 5) :: Animator?
		if not animator then
			-- Fall back to creating one ourselves if the engine somehow didn't.
			animator = Instance.new("Animator")
			animator.Parent = hum
		end
		self._tracks.throw = loadTrack(animator, FeedAnimations.Throw)
		self._tracks.slide = loadTrack(animator, FeedAnimations.Slide)
	end
	if localPlayer.Character then
		bindCharacter(localPlayer.Character)
	end
	localPlayer.CharacterAdded:Connect(bindCharacter)

	Remotes.event("PaintCharges").OnClientEvent:Connect(function(payload)
		if not payload then
			return
		end
		self._charges = payload.count or 0
		self._maxCharges = payload.max or self._maxCharges
		if self._hud and self._hud.setPaintCharges then
			self._hud:setPaintCharges(self._charges, self._maxCharges)
		end
	end)

	Remotes.event("PaintThrowFx").OnClientEvent:Connect(function(payload)
		if not payload then
			return
		end
		self:_renderProjectile(payload.from, payload.to, payload.color, payload.splashes)
	end)
end

function PaintController:setEnabled(enabled: boolean)
	self._enabled = enabled
	if enabled then
		-- Bind throw + slide so the keyboard / mouse / touch button bindings
		-- come alive together. CreateTouchButton=true makes mobile users see
		-- a THROW and SLIDE button auto-stacked in the bottom-right.
		ContextActionService:BindAction(THROW_ACTION, function(_, state, _)
			if state == Enum.UserInputState.Begin then
				self:_tryThrow()
			end
			return Enum.ContextActionResult.Pass
		end, true, Enum.UserInputType.MouseButton1)
		ContextActionService:SetTitle(THROW_ACTION, "THROW")

		ContextActionService:BindAction(SLIDE_ACTION, function(_, state, _)
			if state == Enum.UserInputState.Begin then
				self:_trySlide()
			end
			return Enum.ContextActionResult.Pass
		end, true, Enum.KeyCode.Q)
		ContextActionService:SetTitle(SLIDE_ACTION, "SLIDE")
	else
		-- pcall the unbinds so hot-reload during a match doesn't error the
		-- controller out if an action was never bound this session.
		pcall(function()
			ContextActionService:UnbindAction(THROW_ACTION)
		end)
		pcall(function()
			ContextActionService:UnbindAction(SLIDE_ACTION)
		end)
	end

	if self._hud then
		if enabled then
			if self._hud.setPaintCharges then
				self._hud:setPaintCharges(self._charges, self._maxCharges)
			end
			if self._hud.setPaintReticleVisible then
				self._hud:setPaintReticleVisible(true)
			end
		else
			if self._hud.hidePaintCharges then
				self._hud:hidePaintCharges()
			end
			if self._hud.setPaintReticleVisible then
				self._hud:setPaintReticleVisible(false)
			end
		end
	end
end

-- Sprint is hold on keyboard, tap-toggle on touch. The InputObject's
-- UserInputType tells us which input actually fired so a hybrid device
-- (laptop with touchscreen) does the right thing per press.
function PaintController:_handleSprintAction(state: Enum.UserInputState, inputObj: InputObject)
	local fromTouch = inputObj.UserInputType == Enum.UserInputType.Touch
	if state == Enum.UserInputState.Begin then
		if fromTouch then
			-- Toggle: each tap flips the current state.
			self:_setSprint(not self._sprintActive)
		else
			self:_setSprint(true)
		end
	elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
		-- Touch End = finger lifted off the toggle button → ignore (toggle
		-- state already managed on Begin). Keyboard End = released Shift →
		-- stop sprinting.
		if not fromTouch and self._sprintActive then
			self:_setSprint(false)
		end
	end
end

function PaintController:_setSprint(on: boolean)
	if self._sprintActive == on then
		return
	end
	self._sprintActive = on
	Remotes.event("PaintSprint"):FireServer(on)
end

function PaintController:_tryThrow()
	if self._charges <= 0 then
		return
	end
	local now = os.clock()
	if now - self._lastThrow < THROW_COOLDOWN then
		return
	end
	local character = self._character or localPlayer.Character
	if not character then
		return
	end
	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end

	-- Aim straight along the camera ray, ignoring the local character so
	-- close-range shots don't paint your own feet.
	local screenCenter = cam.ViewportSize * 0.5
	local mouseRay = cam:ViewportPointToRay(screenCenter.X, screenCenter.Y)
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = { character }
	rayParams.IgnoreWater = true
	local hit = Workspace:Raycast(mouseRay.Origin, mouseRay.Direction.Unit * THROW_RANGE, rayParams)
	local targetPos: Vector3
	if hit then
		targetPos = hit.Position
	else
		targetPos = mouseRay.Origin + mouseRay.Direction.Unit * THROW_RANGE
	end

	-- Cap the range claim so the server-side gate doesn't reject this throw.
	local toTarget = targetPos - hrp.Position
	if toTarget.Magnitude > THROW_RANGE then
		targetPos = hrp.Position + toTarget.Unit * (THROW_RANGE - 1)
	end

	self._lastThrow = now
	-- Optimistic local decrement — server will overwrite via PaintCharges if
	-- the throw was rejected. Keeps the UI snappy.
	self._charges = math.max(0, self._charges - 1)
	if self._hud and self._hud.setPaintCharges then
		self._hud:setPaintCharges(self._charges, self._maxCharges)
	end

	-- Play the rig-appropriate throw animation locally. Roblox replicates the
	-- track to other clients automatically, so remote players see the throw.
	local track = self._tracks.throw
	if track then
		track:Stop(0)
		track:Play(0.05)
	end

	Remotes.event("PaintThrow"):FireServer(targetPos)
end

function PaintController:_trySlide()
	local now = os.clock()
	if now - self._lastSlide < SLIDE_COOLDOWN then
		return
	end
	local character = self._character or localPlayer.Character
	if not character then
		return
	end
	local hum = character:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return
	end
	self._lastSlide = now
	-- Play the slide animation, then force-stop after SLIDE_DURATION even if
	-- the asset's intrinsic length is longer (or the track is mis-flagged
	-- as looped) — otherwise the character visibly stays in the slide pose
	-- after the speed boost has already expired. The cooldown (2.5s) is
	-- longer than the duration (0.7s), so chained slides can't overlap and
	-- a stale stop can't kill a fresh slide.
	local track = self._tracks.slide
	if track then
		track:Stop(0)
		track:Play(0.05)
		task.delay(SLIDE_DURATION, function()
			if track and track.IsPlaying then
				track:Stop(0.1)
			end
		end)
	end
	Remotes.event("PaintSlide"):FireServer()
end

-- Spawn a fading flat splat decal (cylinder lying on its side) at `pos`.
-- Used for both the primary impact and the HYPE splash neighbors.
local function spawnSplat(pos: Vector3, color: Color3, diameter: number)
	local splat = Instance.new("Part")
	splat.Name = "PaintSplat"
	splat.Shape = Enum.PartType.Cylinder
	splat.Size = Vector3.new(0.1, diameter, diameter)
	splat.Material = Enum.Material.Neon
	splat.Color = color
	splat.Anchored = true
	splat.CanCollide = false
	splat.CanQuery = false
	splat.CastShadow = false
	splat.Transparency = 0.15
	splat.CFrame = CFrame.new(pos) * CFrame.Angles(0, 0, math.rad(90))
	splat.Parent = Workspace
	TweenService:Create(splat, TweenInfo.new(SPLAT_FADE_TIME), { Transparency = 1 }):Play()
	Debris:AddItem(splat, SPLAT_FADE_TIME + 0.1)
end

-- Render an arcing paint blob from `from` to `to`, plus a fading splat decal
-- at the impact point. If `splashes` is supplied (HYPE throws), additional
-- smaller splats are dropped at each splash position to sell the area-of-
-- effect coverage. Visual only — the actual painting is server-side.
function PaintController:_renderProjectile(from: Vector3, to: Vector3, color: Color3?, splashes: { Vector3 }?)
	if typeof(from) ~= "Vector3" or typeof(to) ~= "Vector3" then
		return
	end
	local renderColor = color or Color3.fromRGB(255, 230, 80)
	local blob = Instance.new("Part")
	blob.Name = "PaintProjectile"
	blob.Shape = Enum.PartType.Ball
	blob.Size = Vector3.new(1.6, 1.6, 1.6)
	blob.Material = Enum.Material.Neon
	blob.Color = renderColor
	blob.Anchored = true
	blob.CanCollide = false
	blob.CanQuery = false
	blob.CastShadow = false
	blob.CFrame = CFrame.new(from)
	blob.Parent = Workspace

	-- Parabolic arc: lerp xz linearly, lerp y with a quadratic bump so the
	-- blob lobs upward halfway through the flight.
	local startTime = os.clock()
	local apexLift = math.min(12, (to - from).Magnitude * 0.18)

	local heartbeat
	heartbeat = game:GetService("RunService").Heartbeat:Connect(function()
		local t = (os.clock() - startTime) / PROJECTILE_FLIGHT_TIME
		if t >= 1 then
			heartbeat:Disconnect()
			blob:Destroy()
			spawnSplat(to, renderColor, 4)
			if splashes then
				for _, pos in splashes do
					if typeof(pos) == "Vector3" then
						spawnSplat(pos, renderColor, 3.2)
					end
				end
			end
			return
		end
		local horizontal = from:Lerp(to, t)
		local arc = Vector3.new(0, apexLift * 4 * t * (1 - t), 0) -- peaks at t=0.5
		blob.CFrame = CFrame.new(horizontal + arc)
	end)
	-- Failsafe so a stuck projectile gets cleaned up.
	Debris:AddItem(blob, PROJECTILE_FLIGHT_TIME + 0.5)
end

return PaintController
