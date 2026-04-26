--!strict
-- SkyLoader — drops in the violet-twilight skybox + atmosphere + lighting.
-- Borrowed from a prior project; the Up/Dn/Lf/Rt/Bk/Ft faces stitch into a
-- purple-gradient skybox, the atmosphere thickens it into a hazy dusk, and
-- the Lighting overrides give the world a lavender wash.

local Lighting = game:GetService("Lighting")

local SkyLoader = {}

local SKYBOX_FACES = {
	SkyboxUp = "rbxassetid://15983964246",
	SkyboxDn = "rbxassetid://15983966825",
	SkyboxLf = "rbxassetid://15983967420",
	SkyboxRt = "rbxassetid://15983966246",
	SkyboxBk = "rbxassetid://15983968922",
	SkyboxFt = "rbxassetid://15983965025",
}

function SkyLoader.apply()
	-- Replace any existing Sky/Atmosphere so re-running doesn't stack instances.
	for _, child in Lighting:GetChildren() do
		if child:IsA("Sky") or child:IsA("Atmosphere") then
			child:Destroy()
		end
	end

	local sky = Instance.new("Sky")
	sky.Name = "GoodVibezSky"
	for face, id in SKYBOX_FACES do
		(sky :: any)[face] = id
	end
	sky.StarCount = 3000
	sky.SunAngularSize = 21
	sky.MoonAngularSize = 11
	sky.CelestialBodiesShown = true
	sky.Parent = Lighting

	local atmos = Instance.new("Atmosphere")
	atmos.Name = "GoodVibezAtmosphere"
	atmos.Density = 0.2
	atmos.Offset = 0.2
	atmos.Color = Color3.fromRGB(95, 70, 145)
	atmos.Decay = Color3.fromRGB(175, 125, 220)
	atmos.Glare = 0.6
	atmos.Haze = 1.2
	atmos.Parent = Lighting

	-- Lighting properties — afternoon-into-dusk lavender wash.
	Lighting.ClockTime = 15
	Lighting.Brightness = 2.2
	Lighting.Ambient = Color3.fromRGB(90, 75, 120)
	Lighting.OutdoorAmbient = Color3.fromRGB(105, 85, 140)
	Lighting.ColorShift_Top = Color3.fromRGB(180, 140, 220)
	Lighting.ColorShift_Bottom = Color3.fromRGB(90, 70, 130)
	Lighting.FogColor = Color3.fromRGB(90, 70, 130)
	Lighting.FogStart = 400
	Lighting.FogEnd = 2000
	Lighting.GlobalShadows = true
	Lighting.EnvironmentDiffuseScale = 1
	Lighting.EnvironmentSpecularScale = 1
end

return SkyLoader
