--!strict
-- Tiny lifetime tracker. Anything `:add`ed gets cleaned up on `:cleanup`.

local Janitor = {}
Janitor.__index = Janitor

function Janitor.new()
	return setmetatable({ _items = {} }, Janitor)
end

function Janitor:add(item)
	table.insert(self._items, item)
	return item
end

function Janitor:cleanup()
	for _, item in self._items do
		local t = typeof(item)
		if t == "RBXScriptConnection" then
			pcall(function()
				item:Disconnect()
			end)
		elseif t == "Instance" then
			pcall(function()
				item:Destroy()
			end)
		elseif t == "function" then
			pcall(item)
		elseif t == "table" and typeof(item.Destroy) == "function" then
			pcall(function()
				item:Destroy()
			end)
		end
	end
	self._items = {}
end

return Janitor
