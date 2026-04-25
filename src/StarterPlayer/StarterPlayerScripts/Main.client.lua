--!strict
-- Client bootstrap.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
Remotes.init()

local Controllers = script.Parent:WaitForChild("Controllers")
local HUDController = require(Controllers:WaitForChild("HUDController"))
local WeaponController = require(Controllers:WaitForChild("WeaponController"))
local MatchController = require(Controllers:WaitForChild("MatchController"))
local BotHuntController = require(Controllers:WaitForChild("BotHuntController"))

local hud = HUDController.new()
local weapon = WeaponController.new(hud)
local match = MatchController.new(weapon, hud)
local botHunt = BotHuntController.new()

weapon:start()
match:start()
botHunt:start()

-- Ensure hub banner is visible right at boot.
print("[TOUCHGRASS] Client up.")
