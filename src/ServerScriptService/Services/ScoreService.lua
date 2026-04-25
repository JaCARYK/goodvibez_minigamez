--!strict
-- High-score persistence per player per map.
-- Uses DataStoreService when available; falls back to in-memory in Studio runs
-- without API access so it never blocks development.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local ScoreService = {}
ScoreService.__index = ScoreService

local STORE_NAME = "TouchGrassScoresV1"

function ScoreService.new()
	local self = setmetatable({}, ScoreService)
	self._cache = {} :: { [number]: { [string]: number } } -- userId -> { mapId = score }
	self._dirty = {} :: { [number]: boolean }
	self._store = nil
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok then
		self._store = store
	end
	self:_wireLifecycle()
	return self
end

function ScoreService:_wireLifecycle()
	Players.PlayerAdded:Connect(function(player)
		self:_loadFor(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		self:_flushFor(player)
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(function()
			self:_loadFor(player)
		end)
	end

	-- BindToClose to flush remaining writes on server shutdown.
	if not RunService:IsStudio() then
		game:BindToClose(function()
			for _, player in Players:GetPlayers() do
				self:_flushFor(player)
			end
		end)
	end
end

function ScoreService:_loadFor(player: Player)
	if self._cache[player.UserId] then
		return
	end
	if self._store then
		local ok, data = pcall(function()
			return self._store:GetAsync(tostring(player.UserId))
		end)
		if ok and typeof(data) == "table" then
			self._cache[player.UserId] = data
			return
		end
	end
	self._cache[player.UserId] = {}
end

function ScoreService:_flushFor(player: Player)
	if not self._dirty[player.UserId] then
		return
	end
	if not self._store then
		self._dirty[player.UserId] = nil
		return
	end
	local cached = self._cache[player.UserId]
	pcall(function()
		self._store:UpdateAsync(tostring(player.UserId), function(prev)
			prev = (typeof(prev) == "table" and prev) or {}
			for mapId, score in cached or {} do
				if (prev[mapId] or 0) < score then
					prev[mapId] = score
				end
			end
			return prev
		end)
	end)
	self._dirty[player.UserId] = nil
end

function ScoreService:get(player: Player, mapId: string): number
	local row = self._cache[player.UserId]
	if not row then
		return 0
	end
	return row[mapId] or 0
end

function ScoreService:getAll(player: Player): { [string]: number }
	return table.clone(self._cache[player.UserId] or {})
end

-- Returns true if the score was a new personal best.
function ScoreService:reportScore(player: Player, mapId: string, score: number): boolean
	local row = self._cache[player.UserId]
	if not row then
		return false
	end
	local prev = row[mapId] or 0
	if score > prev then
		row[mapId] = score
		self._dirty[player.UserId] = true
		return true
	end
	return false
end

return ScoreService
