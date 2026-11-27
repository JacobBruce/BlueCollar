-- Marks the active Blue Collar client's home on the minimap.
-- Delivery jobs get this from the freelance app. These jobs use another tab, so the mark is added here.

local M = {}

local trackedSite = nil
local preparedOrders = {}
local listingScanElapsed = 2
local listingScanFailed = false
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

local function hasHome(character)
	if character == nil then
		return false
	end
	local ok, home = pcall(function()
		return character:GetHomeSiteEntityId(false)
	end)
	return ok and idValue(home) ~= nil and idValue(home) ~= 0
end

local function hideHomelessListings()
	local freelance = manager("FB2FreelanceManager")
	if freelance == nil or freelance.OrderSummaryMap == nil then
		return
	end
	local removeIds = {}
	local scanned = pcall(function()
		for summaryId, summary in pairs(freelance.OrderSummaryMap) do
			local template = ""
			local client = nil
			if summary ~= nil then
				template = tostring(summary.TemplateId or "")
				client = summary.ClientInfo
			end
			if template:sub(1, 9) == "BC_Order_" and client ~= nil then
				local character = findCharacter(client.EntityId)
				if character ~= nil and not hasHome(character) then
					removeIds[#removeIds + 1] = summaryId
				end
			end
		end
	end)
	if not scanned then
		if not listingScanFailed then
			print("[BlueCollar] Could not read freelance listings")
			listingScanFailed = true
		end
		return
	end
	if #removeIds == 0 then
		return
	end
	for _, summaryId in ipairs(removeIds) do
		freelance.OrderSummaryMap[summaryId] = nil
	end
	local reverse = freelance.SummaryEntityToSummaryIdMap
	if reverse ~= nil then
		pcall(function()
			local drop = {}
			for entityId, summaryId in pairs(reverse) do
				for _, removedId in ipairs(removeIds) do
					if summaryId == removedId then
						drop[#drop + 1] = entityId
					end
				end
			end
			for _, entityId in ipairs(drop) do
				reverse[entityId] = nil
			end
		end)
	end
	pcall(function()
		freelance:SendOrderSummaryList()
	end)
	print("[BlueCollar] Hid " .. tostring(#removeIds) .. " listing(s) with no client home")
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
	local character = findCharacter(client.EntityId)
	if character ~= nil then
		local ok, home = pcall(function()
			return character:GetHomeSiteEntityId(false)
		end)
		if ok and idValue(home) ~= nil and idValue(home) ~= 0 then
			return home
		end
	end
	if idValue(client.SpawnSiteEntityId) ~= nil and idValue(client.SpawnSiteEntityId) ~= 0 then
		return client.SpawnSiteEntityId
	end
	return client.EntityId
end

local function markClientHome(order)
	local site = clientSite(order)
	if site == nil then
		clearMark()
		return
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
	listingScanElapsed = listingScanElapsed + (dt or 0)
	if listingScanElapsed >= 2 then
		listingScanElapsed = 0
		pcall(hideHomelessListings)
	end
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
