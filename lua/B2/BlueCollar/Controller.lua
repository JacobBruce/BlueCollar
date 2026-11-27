-- Marks the active Blue Collar client's home on the minimap.
-- Delivery jobs get this from the freelance app. These jobs use another tab, so the mark is added here.

local M = {}

local trackedSite = nil
local preparedOrders = {}
local clientSite

local function cli(command)
	local ok, success, _, data = pcall(inzoi.cli.execute, command)
	if not ok or not success then
		return nil
	end
	if type(data) == "table" then
		return data
	end
	if type(data) ~= "string" or data == "" then
		return nil
	end
	local entityId = data:match('"entity_id"%s*:%s*(%-?%d+)')
	if entityId then
		return { entity_id = tonumber(entityId) }
	end
	return nil
end

local function idValue(entityId)
	if type(entityId) == "number" then
		return entityId
	end
	if entityId == nil then
		return nil
	end
	local ok, value = pcall(function()
		return entityId.Value
	end)
	if ok then
		return tonumber(value)
	end
	return tonumber(entityId)
end

local function manager(name)
	local ok, result = pcall(inzoi.getB2Manager, name)
	if ok then
		return result
	end
	return nil
end

local function findCharacter(id)
	local entities = manager("FB2EntityManager")
	if entities == nil or id == nil then
		return nil
	end
	local ok, character = pcall(function()
		return entities:FindCharacter(id)
	end)
	if ok then
		return character
	end
	return nil
end

local function possessedCharacter()
	local data = cli("entity.get_possessed")
	if data == nil then
		return nil
	end
	return findCharacter(data.entity_id)
end

local function sameId(left, right)
	return idValue(left) ~= nil and idValue(left) == idValue(right)
end

local function clearMark()
	if trackedSite == nil then
		return
	end
	local minimap = manager("FB2MinimapManager")
	if minimap ~= nil then
		pcall(function()
			minimap:RemoveTrackedEntity(trackedSite)
		end)
	end
	trackedSite = nil
end

local function component(object, name, index)
	if object == nil then
		return nil
	end
	local enum = inzoi.EB2ComponentType and inzoi.EB2ComponentType[name] or index
	local ok, value = pcall(function()
		return object:GetComponent(enum)
	end)
	if ok then
		return value
	end
	return nil
end

local function prepareCleanHouse(order, character)
	local template = tostring(order.TemplateId or "")
	if template:sub(1, 16) ~= "BC_Order_Cleaner" then
		return
	end
	local key = tostring(idValue(order.OrderInstanceId) or template)
	if preparedOrders[key] then
		return
	end
	local siteId = clientSite(order)
	if siteId == nil then
		return
	end
	local locatedOk, located = pcall(function()
		return character:GetLocatedSiteId()
	end)
	if not locatedOk or not sameId(located, siteId) then
		return
	end
	local entities = manager("FB2EntityManager")
	if entities == nil then
		return
	end
	local siteOk, site = pcall(function()
		return entities:FindSite(siteId)
	end)
	if not siteOk or site == nil then
		return
	end
	pcall(function()
		site.ReservedSpawnDustyCount = 5
	end)
	pcall(function()
		site:SpawnDusty()
	end)
	local function prepareObject(objectId)
		local object = entities:FindGameObject(objectId)
		if object == nil then
			return
		end
		local setOk, setId = pcall(function()
			return object:GetObjectSelectionSetId()
		end)
		local selection = setOk and tostring(setId or "") or ""
		if selection == "Shower03" then
			local dusty = component(object, "Dusty", 38)
			if dusty ~= nil then
				dusty:SetDustyValue(1, true)
			end
		elseif selection == "TrashCan02" then
			local state = component(object, "State", 12)
			if state ~= nil then
				state:ChangeState("Broken", "Broken", character:GetEntityId())
			end
		end
	end
	pcall(function()
		local objects = site:GetObjects()
		local walked = pcall(function()
			for _, objectId in pairs(objects) do
				prepareObject(objectId)
			end
		end)
		if walked or objects == nil then
			return
		end
		for index = 1, #objects do
			prepareObject(objects[index])
		end
	end)
	preparedOrders[key] = true
	print("[BlueCollar] Prepared the client's home for cleaning")
end

function clientSite(order)
	local client = order.ClientInfo
	if client == nil then
		return nil
	end
	-- The job picks a home and places the client there. That site is the destination.
	if idValue(client.SpawnSiteEntityId) ~= nil and idValue(client.SpawnSiteEntityId) ~= 0 then
		return client.SpawnSiteEntityId
	end
	local character = findCharacter(client.EntityId)
	if character ~= nil then
		local ok, home = pcall(function()
			return character:GetHomeSiteEntityId(false)
		end)
		if ok and idValue(home) ~= nil and idValue(home) ~= 0 then
			return home
		end
	end
	return nil
end

local function markClientHome(order)
	local site = clientSite(order)
	if site == nil then
		clearMark()
		return
	end
	-- Delivery switches the building's map icon into a mission marker. Ask for the same on this house.
	local freelance = manager("FB2FreelanceManager")
	if freelance ~= nil and freelance.FreelanceMissionSiteEntityIds ~= nil then
		pcall(function()
			local marks = freelance.FreelanceMissionSiteEntityIds
			local found = false
			for _, marked in pairs(marks) do
				if sameId(marked, site) then
					found = true
				end
			end
			if not found then
				marks[#marks + 1] = site
			end
		end)
	end
	if sameId(site, trackedSite) then
		return
	end
	clearMark()
	local minimap = manager("FB2MinimapManager")
	if minimap == nil then
		return
	end
	local ok = pcall(function()
		minimap:AddTrackedEntity(site, inzoi.EB1MinimapMarkColorType.FreelanceTarget)
	end)
	if ok then
		trackedSite = site
	end
end

local function activeBlueCollarOrder()
	local character = possessedCharacter()
	local freelance = manager("FB2FreelanceManager")
	if character == nil or freelance == nil then
		return nil
	end
	local ok, order = pcall(function()
		return freelance:GetActiveOrderInstance(character:GetEntityId())
	end)
	if not ok or order == nil then
		return nil
	end
	local template = tostring(order.TemplateId or "")
	if template:sub(1, 9) ~= "BC_Order_" then
		return nil
	end
	return order
end

---@param self table
---@param owner FB2TimeManager
function M.on_begin(self, owner)
	print("[BlueCollar] Client home marker ready")
end

---@param self table
---@param owner FB2TimeManager
---@param dt number
function M.on_tick(self, owner, dt)
	local ok, problem = pcall(function()
		local order = activeBlueCollarOrder()
		if order == nil then
			clearMark()
			return
		end
		markClientHome(order)
		local character = possessedCharacter()
		if character ~= nil then
			prepareCleanHouse(order, character)
		end
	end)
	if not ok then
		print("[BlueCollar] Marker update failed: " .. tostring(problem))
	end
end

---@param self table
---@param owner FB2TimeManager
function M.on_end(self, owner)
	clearMark()
end

return M
