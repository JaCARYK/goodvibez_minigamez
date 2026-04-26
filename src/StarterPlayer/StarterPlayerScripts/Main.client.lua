--!strict
-- Client bootstrap.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
Remotes.init()

local Controllers = script.Parent:WaitForChild("Controllers")
local HUDController = require(Controllers:WaitForChild("HUDController"))
local WeaponController = require(Controllers:WaitForChild("WeaponController"))
local PaintController = require(Controllers:WaitForChild("PaintController"))
local MatchController = require(Controllers:WaitForChild("MatchController"))
local AudioController = require(Controllers:WaitForChild("AudioController"))
local PartyController = require(Controllers:WaitForChild("PartyController"))
local WelcomeController = require(Controllers:WaitForChild("WelcomeController"))

local hud = HUDController.new()
local weapon = WeaponController.new(hud)
local paint = PaintController.new(hud)
local match = MatchController.new(weapon, hud, paint)
local audio = AudioController.new()
local party = PartyController.new()
local welcome = WelcomeController.new()

weapon:start()
paint:start()
match:start()
audio:start()
party:start()
welcome:start()

-- Ensure hub banner is visible right at boot.
print("[GOOD VIBEZ] Client up.")
