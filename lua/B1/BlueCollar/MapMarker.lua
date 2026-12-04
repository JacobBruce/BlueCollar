-- Marks the Blue Collar job house on the world map. map.set_marker swaps the house's pin for the
-- pulsing freelance-order icon, but it is a client command, so the job controller (B2) sends the
-- house's site name here. The world map has one such slot, shared with freelance order markers,
-- so the controller resends it every few seconds while a job runs; setting it again only moves
-- the same marker.

local M = {}

local MARKER_ID = "bluecollar.job"
local markedSite = nil

local function run(command)
	local ok, success, message = pcall(inzoi.cli.execute, command)
	return ok and success == true, ok and tostring(message) or tostring(success)
end

---@param self table
---@param owner FB2Character
---@param messageType string
---@param content string
function M.on_lua_message(self, owner, messageType, content)
	if messageType == "bc_marker" and type(content) == "string" and content ~= "" then
		local site = content:gsub('"', "")
		local ok, message = run('map.set_marker id=' .. MARKER_ID .. ' site_id="' .. site .. '" world_map=true')
		-- Only log changes; the controller repeats the same request every few seconds.
		if site ~= markedSite or not ok then
			print("[BlueCollar] Map marker on " .. site .. ": " .. tostring(ok) .. " (" .. message .. ")")
		end
		markedSite = ok and site or nil
	elseif messageType == "bc_marker_clear" then
		local ok, message = run("map.clear_marker id=" .. MARKER_ID)
		if markedSite ~= nil or not ok then
			print("[BlueCollar] Map marker cleared: " .. tostring(ok) .. " (" .. message .. ")")
		end
		markedSite = nil
	end
end

return M
