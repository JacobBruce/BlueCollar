-- Shows Blue Collar messages relayed from the simulation thread when B2 cannot open a toast itself.

local M = {}

---@param self table
---@param owner FB2Character
---@param messageType string
---@param content string
function M.on_lua_message(self, owner, messageType, content)
	if messageType ~= "bc_toast" or type(content) ~= "string" then
		return
	end
	local escaped = content:gsub('"', "'")
	inzoi.cli.execute('toast.show message="' .. escaped .. '" lifetime=8 immediate=true')
end

return M
