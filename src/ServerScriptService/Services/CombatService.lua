--!strict
-- Authoritative combat: validates client fire requests, raycasts on the server,
-- applies damage + knockback, broadcasts visual hits to all clients.
-- Players → players (in PvP modes), and players → "trolls" (NPCs in BlockParty).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GameConfig = require(Shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local Remotes = require(Shared:WaitForChild("Remotes"))

local CombatService = {}
CombatService.__index = CombatService

function CombatService.new()
	local self = setmetatable({}, CombatService)
	self._lastFireAt = {} :: { [Player]: number }
	self._eligible = {} :: { [Player]: boolean } -- which players are allowed to fire (in match)
	self._teams = {} :: { [Player]: string } -- optional team tag per player
	self._modeId = nil :: string?
	self._onFireHandler = nil :: ((Player, Instance?, Vector3, string?) -> ())?
	return self
end

function CombatService:setOnFireHandler(handler: ((Player, Instance?, Vector3, string?) -> ())?)
	self._onFireHandler = handler
end

function CombatService:start()
	Remotes.event("FireWeapon").OnServerEvent:Connect(function(player, originPos, direction)
		if typeof(originPos) ~= "Vector3" or typeof(direction) ~= "Vector3" then
			return
		end
		self:_handleFire(player, originPos, direction)
	end)
end

function CombatService:setMode(modeId: string?)
	self._modeId = modeId
end

function CombatService:setEligible(player: Player, ok: boolean)
	if ok then
		self._eligible[player] = true
	else
		self._eligible[player] = nil
	end
end

function CombatService:setTeam(player: Player, team: string?)
	self._teams[player] = team
end

function CombatService:resetMatch()
	self._eligible = {}
	self._teams = {}
	self._lastFireAt = {}
end

function CombatService:_handleFire(player: Player, originPos: Vector3, direction: Vector3)
	if not self._eligible[player] then
		return
	end

	local now = os.clock()
	local last = self._lastFireAt[player] or 0
	if now - last < GameConfig.SPLAT_GUN_FIRE_RATE then
		return
	end
	self._lastFireAt[player] = now

	local character = player.Character
	if not character then
		return
	end
	local hrp = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end

	-- Sanity: client-claimed origin must be near the actual character.
	if (hrp.Position - originPos).Magnitude > 18 then
		originPos = hrp.Position
	end

	local dir = direction
	if dir.Magnitude < 0.0001 then
		return
	end
	dir = dir.Unit * GameConfig.SPLAT_GUN_RANGE

	-- Raycast, ignoring the shooter's character.
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.IgnoreWater = true
	local result = workspace:Raycast(originPos, dir, params)

	local hitPos = result and result.Position or (originPos + dir)
	local hitInstance = result and result.Instance

	-- Damage handling.
	local damageColor = self:_colorForTeam(self._teams[player])
	if hitInstance then
		local model = hitInstance:FindFirstAncestorOfClass("Model")
		local hum = model and (model:FindFirstChildOfClass("Humanoid") :: Humanoid?)
		if hum and hum.Health > 0 and model and not model:GetAttribute("Invulnerable") then
			local hitPlayer = Players:GetPlayerFromCharacter(model)
			local sameTeam = false
			if hitPlayer and self._teams[player] and self._teams[hitPlayer] then
				sameTeam = self._teams[player] == self._teams[hitPlayer]
			end
			-- In FFA modes there are no teams so always damage.
			if not sameTeam then
				hum:TakeDamage(GameConfig.SPLAT_GUN_DAMAGE)
				self:_applyKnockback(model, dir.Unit)
				if hitPlayer then
					Remotes.event("DamageDealt")
						:FireClient(player, hitPlayer.Name, hitPlayer.UserId)
				else
					-- NPC kill — hit feedback for the shooter regardless.
					Remotes.event("DamageDealt"):FireClient(player, model.Name, 0)
				end
			end
		end
	end

	-- Broadcast visual hit to all clients (laser bolt / paint splat).
	Remotes.event("WeaponHit"):FireAllClients({
		from = originPos,
		to = hitPos,
		color = damageColor,
		shooter = player.UserId,
	})

	-- Fire mode-specific hook (lets Feed map paint tiles, etc.).
	if self._onFireHandler then
		pcall(self._onFireHandler, player, hitInstance, hitPos, self._teams[player])
	end
end

function CombatService:_applyKnockback(model: Model, direction: Vector3)
	local hrp = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hrp then
		return
	end
	-- Brief impulse via VectorForce.
	local attach = Instance.new("Attachment")
	attach.Parent = hrp
	local force = Instance.new("VectorForce")
	force.Attachment0 = attach
	force.RelativeTo = Enum.ActuatorRelativeTo.World
	force.ApplyAtCenterOfMass = true
	force.Force = direction * GameConfig.SPLAT_GUN_KNOCKBACK * 1500
	force.Parent = hrp
	task.delay(0.12, function()
		force:Destroy()
		attach:Destroy()
	end)
end

function CombatService:_colorForTeam(team: string?): Color3
	if team == "TRUTH" then
		return Color3.fromRGB(80, 220, 255)
	elseif team == "HYPE" then
		return Color3.fromRGB(255, 90, 200)
	end
	return Color3.fromRGB(255, 230, 80)
end

return CombatService
