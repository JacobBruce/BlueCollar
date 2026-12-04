-- Client-side work for the Blue Collar job controller (B2/BlueCollar/Controller.lua). These are
-- client commands, so the controller sends what to do as Lua messages to the possessed Zoi.
--
--   bc_marker <site>     Marks the job house on the world map: map.set_marker swaps its pin for the
--                        pulsing freelance-order icon. The map has one such slot, shared with
--                        freelance order markers, so the controller resends it every few seconds.
--   bc_marker_clear      Removes it when the job ends.
--   bc_schedule <list>   Today's listing hours, "OrderId:start:end;..." (0:0 = not listed today).
--                        data.patch sets each Blue Collar template's hours, and the game's hourly
--                        freelance refresh then lists and removes the jobs by itself.

local M = {}

local MARKER_ID = "bluecollar.job"
local markedSite = nil
local appliedSchedule = nil

local function run(command)
	local ok, success, message = pcall(inzoi.cli.execute, command)
	return ok and success == true, ok and tostring(message) or tostring(success)
end

local function setTemplateHour(orderId, field, hour)
	local query = "FreelanceOrderTemplate[Id=" .. orderId .. "].Condition." .. field
	if inzoi.cli.execute_with_params ~= nil then
		local ok, success, message = pcall(inzoi.cli.execute_with_params, "data.patch", {
			method = "Override",
			query = query,
			value = tostring(hour),
		})
		if ok then
			return success == true, tostring(message)
		end
	end
	return run('data.patch method=Override query="' .. query .. '" value=' .. tostring(hour))
end

local function applySchedule(schedule)
	if schedule == appliedSchedule then
		return
	end
	local count, failed = 0, 0
	for orderId, startHour, endHour in schedule:gmatch("([^:;]+):(%d+):(%d+)") do
		count = count + 1
		local startOk, startMessage = setTemplateHour(orderId, "StartHour", startHour)
		local endOk, endMessage = setTemplateHour(orderId, "EndHour", endHour)
		if not (startOk and endOk) then
			failed = failed + 1
			print("[BlueCollar] Listing hours not set for " .. orderId .. ": " .. startMessage .. " / " .. endMessage)
		end
	end
	print("[BlueCollar] Listing hours set for " .. tostring(count - failed) .. " of " .. tostring(count) .. " jobs")
	if failed == 0 then
		appliedSchedule = schedule
	end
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
	elseif messageType == "bc_schedule" and type(content) == "string" and content ~= "" then
		applySchedule(content)
	end
end

return M
