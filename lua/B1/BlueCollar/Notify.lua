-- Shows Blue Collar messages relayed from the simulation thread.
-- Map markers are a client command, so the job controller asks this script to place them.

local M = {}

local function markerCommand(content)
	local siteId, x, y, z = tostring(content or ""):match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
	if siteId ~= nil and siteId ~= "" then
		local quoted = siteId:gsub('"', "")
		local ok, message = inzoi.cli.execute('map.set_marker id=bluecollar.job site_id="' .. quoted .. '" world_map=true')
		print("[BlueCollar] Map marker " .. tostring(ok) .. " for " .. quoted .. " (" .. tostring(message) .. ")")
		if ok then
			return
		end
	end
	if x ~= nil and x ~= "" and y ~= nil and y ~= "" then
		local ok, message = inzoi.cli.execute("map.set_marker id=bluecollar.job x=" .. x .. " y=" .. y .. " z=" .. (z or "0") .. " world_map=false")
		print("[BlueCollar] Map marker at coordinates " .. tostring(ok) .. " (" .. tostring(message) .. ")")
	end
end

---@param self table
---@param owner FB2Character
---@param messageType string
---@param content string
function M.on_lua_message(self, owner, messageType, content)
	if messageType == "bc_toast" and type(content) == "string" then
		local escaped = content:gsub('"', "'")
		inzoi.cli.execute('toast.show message="' .. escaped .. '" lifetime=8 immediate=true')
		return
	end
	if messageType == "bc_marker" then
		markerCommand(content)
		return
	end
	if messageType == "bc_marker_clear" then
		local ok, message = inzoi.cli.execute("map.clear_marker id=bluecollar.job")
		print("[BlueCollar] Map marker cleared " .. tostring(ok) .. " (" .. tostring(message) .. ")")
	end
end

return M
