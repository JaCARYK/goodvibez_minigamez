--!strict
-- AudioController — context-aware looping music + SFX with auto-ducking.
--
-- Five music tracks: a chill lobby loop, a Block Party loop, a doomscrolling
-- Tower loop (floors 1–4), a peaceful Tower-grass loop (top floor), and a
-- Feed arena loop. The lobby track plays from boot and during any non-themed
-- map. Block Party swaps in on MatchStart for that map; Tower swaps in on
-- MatchStart for DOOMSCROLL TOWER and then per-player toggles between the
-- doomscroll and grass tracks based on TowerMusicZone events from the
-- server; Feed swaps in on MatchStart for THE FEED. MatchEnd always returns
-- to the lobby track.
--
-- SFX (correct/aw-man, wrong/laugh) duck the active music track via a token
-- counter so overlapping or sequenced sounds don't fight each other.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Remotes = require(Shared:WaitForChild("Remotes"))
local Maps = require(Shared:WaitForChild("Constants"):WaitForChild("Maps"))

local AudioController = {}
AudioController.__index = AudioController

local MUSIC_VOLUME = 0.45
local MUSIC_DUCK_FACTOR = 0.22
local SFX_VOLUME = 0.85
local DUCK_FADE_DOWN = 0.12
local DUCK_FADE_UP = 0.35
local CROSSFADE_TIME = 0.7

local LOBBY_MUSIC_ID = "139585545177642"
local BP_MUSIC_ID = "134486423977048"
local TOWER_MUSIC_ID = "117149792756362"
local TOWER_GRASS_MUSIC_ID = "78981247339724"
local FEED_MUSIC_ID = "116228192742742"
local SFX_IDS = {
	Correct = "121226652405787",
	AwMan = "110925305651228",
	Wrong = "138194950178546",
	Laugh = "127738760422836",
}

local function makeSound(id: string, parent: Instance, volume: number, looped: boolean): Sound
	local s = Instance.new("Sound")
	s.SoundId = "rbxassetid://" .. id
	s.Volume = volume
	s.Looped = looped
	s.Parent = parent
	return s
end

function AudioController.new()
	local self = setmetatable({}, AudioController)

	-- All music tracks are constructed up front so swapping is just a fade.
	-- Inactive tracks stay at volume 0; active track is at MUSIC_VOLUME (or
	-- MUSIC_VOLUME * DUCK_FACTOR while ducked).
	self._lobbyMusic = makeSound(LOBBY_MUSIC_ID, SoundService, 0, true)
	self._bpMusic = makeSound(BP_MUSIC_ID, SoundService, 0, true)
	self._towerMusic = makeSound(TOWER_MUSIC_ID, SoundService, 0, true)
	self._towerGrassMusic = makeSound(TOWER_GRASS_MUSIC_ID, SoundService, 0, true)
	self._feedMusic = makeSound(FEED_MUSIC_ID, SoundService, 0, true)

	self._sfx = {} :: { [string]: Sound }
	for name, id in SFX_IDS do
		self._sfx[name] = makeSound(id, SoundService, SFX_VOLUME, false)
	end

	self._activeTrack = self._lobbyMusic
	self._duckTokens = 0
	return self
end

local function targetVolume(ducked: boolean): number
	return ducked and (MUSIC_VOLUME * MUSIC_DUCK_FACTOR) or MUSIC_VOLUME
end

function AudioController:_setMusicDucked(ducked: boolean)
	local fade = ducked and DUCK_FADE_DOWN or DUCK_FADE_UP
	TweenService:Create(self._activeTrack, TweenInfo.new(fade), { Volume = targetVolume(ducked) })
		:Play()
end

function AudioController:_duck(on: boolean)
	if on then
		self._duckTokens += 1
		if self._duckTokens == 1 then
			self:_setMusicDucked(true)
		end
	else
		self._duckTokens = math.max(0, self._duckTokens - 1)
		if self._duckTokens == 0 then
			self:_setMusicDucked(false)
		end
	end
end

function AudioController:_playOne(sound: Sound)
	self:_duck(true)
	sound:Stop()
	sound:Play()

	local released = false
	local function release()
		if released then
			return
		end
		released = true
		self:_duck(false)
	end

	sound.Ended:Once(release)
	-- Failsafe: if the asset never fires Ended (load failure, etc.), restore
	-- music after 6s anyway so the world doesn't stay quiet.
	task.delay(6, release)
end

function AudioController:_playSequence(first: Sound, gap: number, second: Sound)
	self:_playOne(first)
	task.delay(gap, function()
		self:_playOne(second)
	end)
end

function AudioController:_swapTrack(newTrack: Sound)
	if newTrack == self._activeTrack then
		return
	end
	local outgoing = self._activeTrack
	self._activeTrack = newTrack

	-- Make sure the new track is actually playing before we fade it in.
	if not newTrack.IsPlaying then
		newTrack.Volume = 0
		newTrack:Play()
	end
	-- Fade the new track up (respecting current duck state) and fade the
	-- outgoing track down to silence in parallel.
	local resumeDucked = self._duckTokens > 0
	TweenService
		:Create(newTrack, TweenInfo.new(CROSSFADE_TIME), { Volume = targetVolume(resumeDucked) })
		:Play()
	local outTween = TweenService:Create(outgoing, TweenInfo.new(CROSSFADE_TIME), { Volume = 0 })
	outTween:Play()
	outTween.Completed:Once(function()
		-- Stop the outgoing track entirely so we don't pay for two streams.
		outgoing:Stop()
	end)
end

function AudioController:start()
	-- Lobby music kicks off at boot. The BP track is dormant until MatchStart.
	self._lobbyMusic:Play()
	self._lobbyMusic.Volume = 0
	TweenService:Create(self._lobbyMusic, TweenInfo.new(CROSSFADE_TIME), { Volume = MUSIC_VOLUME })
		:Play()

	Remotes.event("MatchStart").OnClientEvent:Connect(function(payload)
		if payload and payload.mapId == Maps.BLOCK_PARTY then
			self:_swapTrack(self._bpMusic)
		elseif payload and payload.mapId == Maps.TOWER then
			-- Tower opens on the doomscroll loop; TowerMusicZone events swap to
			-- the grass loop once a player actually reaches the top floor.
			self:_swapTrack(self._towerMusic)
		elseif payload and payload.mapId == Maps.FEED then
			self:_swapTrack(self._feedMusic)
		else
			-- Other maps stick with lobby music — they don't have their own
			-- track yet and silence would feel weirder than continuity.
			self:_swapTrack(self._lobbyMusic)
		end
	end)

	Remotes.event("MatchEnd").OnClientEvent:Connect(function()
		self:_swapTrack(self._lobbyMusic)
	end)

	Remotes.event("TowerMusicZone").OnClientEvent:Connect(function(payload)
		if not payload or not payload.zone then
			return
		end
		if payload.zone == "grass" then
			self:_swapTrack(self._towerGrassMusic)
		else
			self:_swapTrack(self._towerMusic)
		end
	end)

	Remotes.event("PromptResolve").OnClientEvent:Connect(function(payload)
		if not payload or payload.intro then
			return
		end
		if payload.wasGood then
			self:_playSequence(self._sfx.Correct, 0.55, self._sfx.AwMan)
		else
			self:_playSequence(self._sfx.Wrong, 0.45, self._sfx.Laugh)
		end
	end)
end

return AudioController
