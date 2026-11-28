-- Runs the active Blue Collar job: walks the worker to the client's home, unlocks its doors,
-- marks it on the minimap, and flags the worker while they are inside so the job's chores show.

local M = {}

local AT_CLIENT_BUFF = "BC_Buff_AtClientHome"
local BUFF_REFRESH_SECONDS = 10

local trackedSite = nil
local preparedOrders = {}
local job = nil

local function runCli(command)
	local ok, success, message, data = pcall(inzoi.cli.execute, command)
	if not ok or not success then
		return nil, ok and tostring(message) or tostring(success)
	end
	if type(data) ~= "string" then
		return "", nil
	end
	return data, nil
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

local function describe(value)
	if value == nil then
		return "nil"
	end
	local id = idValue(value)
	if id ~= nil then
		return tostring(id)
	end
	return tostring(value)
end

local function validId(entityId)
	local value = idValue(entityId)
	return value ~= nil and value ~= 0
end

local function sameId(left, right)
	return idValue(left) ~= nil and idValue(left) == idValue(right)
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
	local data = runCli("entity.get_possessed")
	local entityId = data and data:match('"entity_id"%s*:%s*(%-?%d+)')
	if entityId == nil then
		return nil
	end
	return findCharacter(tonumber(entityId))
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

local function forEachSiteObject(siteId, visit)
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
		local objects = site:GetObjects()
		if objects == nil then
			return
		end
		local function visitId(objectId)
			local object = entities:FindGameObject(objectId)
			if object ~= nil then
				pcall(visit, object, objectId)
			end
		end
		local walked = pcall(function()
			for _, objectId in pairs(objects) do
				visitId(objectId)
			end
		end)
		if not walked then
			for index = 1, #objects do
				visitId(objects[index])
			end
		end
	end)
	return site
end

local function clientSite(order)
	local client = order.ClientInfo
	if client == nil then
		return nil
	end
	-- The job picks a home and places the client there. That site is the destination.
	if validId(client.SpawnSiteEntityId) then
		return client.SpawnSiteEntityId
	end
	local character = findCharacter(client.EntityId)
	if character ~= nil then
		local ok, home = pcall(function()
			return character:GetHomeSiteEntityId(false)
		end)
		if ok and validId(home) then
			return home
		end
	end
	return nil
end

local lastPlaceLog = ""

local function logPlace(character, siteId, inside, buffNote)
	local locatedId, locatedName = "?", "?"
	pcall(function()
		locatedId = describe(character:GetLocatedSiteId())
	end)
	pcall(function()
		locatedName = tostring(character:GetLocatedSiteDtId())
	end)
	local jobName = "?"
	local entities = manager("FB2EntityManager")
	if entities ~= nil then
		pcall(function()
			local site = entities:FindSite(siteId)
			jobName = site and tostring(site:GetSiteId()) or "no-site"
		end)
	end
	local line = "[BlueCollar] job=" .. describe(siteId) .. " (" .. jobName .. ") here=" .. locatedId .. " (" .. locatedName .. ") inside=" .. tostring(inside) .. " buff=" .. buffNote
	if line ~= lastPlaceLog then
		print(line)
		lastPlaceLog = line
	end
end

local function isAtSite(character, siteId)
	local ok, located = pcall(function()
		return character:GetLocatedSiteId()
	end)
	if ok and sameId(located, siteId) then
		return true
	end
	-- The inside of a house can be a different site from the lot the job picked.
	local entities = manager("FB2EntityManager")
	if entities == nil then
		return false
	end
	local hereOk, here = pcall(function()
		return character:GetLocatedSiteDtId()
	end)
	local siteOk, site = pcall(function()
		return entities:FindSite(siteId)
	end)
	if not hereOk or not siteOk or site == nil or here == nil then
		return false
	end
	local jobSiteOk, jobSite = pcall(function()
		return site:GetSiteId()
	end)
	return jobSiteOk and tostring(here) == tostring(jobSite)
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

local function markSite(siteId)
	if sameId(siteId, trackedSite) then
		return
	end
	clearMark()
	local minimap = manager("FB2MinimapManager")
	if minimap == nil then
		return
	end
	local ok = pcall(function()
		minimap:AddTrackedEntity(siteId, inzoi.EB1MinimapMarkColorType.FreelanceTarget)
	end)
	if ok then
		trackedSite = siteId
	end
end

-- Same walk the map's "Go Here" button queues.
local function walkToSite(character, siteId)
	local workerId = idValue(character:GetEntityId())
	local data, problem = runCli("movement.get_site_move_interaction target_entity_id=" .. idValue(siteId) .. " entity_id=" .. workerId)
	print("[BlueCollar] Walk to " .. describe(siteId) .. ": " .. tostring(data or problem))
	local bagId = data and data:match('"interaction_bag_id"%s*:%s*"([^"]+)"')
	local targetId = data and data:match('"target_entity_id"%s*:%s*(%-?%d+)')
	if bagId == nil or targetId == nil then
		print("[BlueCollar] Could not plan the walk to the client's home")
		return
	end
	runCli("interaction.execute entity_id=" .. workerId .. " interaction_bag_id=" .. bagId .. " target_entity_id=" .. targetId)
end

local function isDoor(object)
	local tagsOk, tags = pcall(function()
		return object:GetObjectTags()
	end)
	if tagsOk and tags ~= nil then
		local found = false
		pcall(function()
			for _, tag in pairs(tags) do
				if tostring(tag) == "Door" then
					found = true
				end
			end
		end)
		if found then
			return true
		end
	end
	local idOk, tableId = pcall(function()
		return object:GetObjectTableId()
	end)
	return idOk and tostring(tableId):find("Door") ~= nil
end

-- Doors only load with the house, so this keeps trying until at least one door is found.
local function unlockDoors(character, siteId)
	local unlocked = 0
	forEachSiteObject(siteId, function(object, objectId)
		if isDoor(object) then
			local doorSite = siteId
			local siteOk, located = pcall(function()
				return object:GetLocatedSiteId()
			end)
			if siteOk and validId(located) then
				doorSite = located
			end
			character:GrantKnockDoorVisitSitePrivilege(objectId, doorSite)
			unlocked = unlocked + 1
		end
	end)
	return unlocked > 0
end

local function goSucceeded(character, templateId)
	local quest = component(character, "Quest", 53)
	if quest == nil or quest.TodayQuestHistoryData == nil then
		return false
	end
	local questId = tostring(templateId):gsub("BC_Order_", "BC_Quest_")
	local data = nil
	for id, row in pairs(quest.TodayQuestHistoryData) do
		if tostring(id):lower() == questId:lower() then
			data = row
		end
	end
	local elements = data and (data.HistoryElementMap or data.historyElementMap)
	if elements == nil then
		return false
	end
	for id, element in pairs(elements) do
		local missionId = tostring(id):lower()
		if missionId:sub(-3) == "_go" and (element.IsSuccess or element.isSuccess) then
			return true
		end
	end
	return false
end

local function inRoom(character, siteId)
	local entities = manager("FB2EntityManager")
	local site = nil
	if entities ~= nil then
		local siteOk, found = pcall(function()
			return entities:FindSite(siteId)
		end)
		if siteOk then
			site = found
		end
	end
	if site ~= nil then
		local purposeOk, purpose = pcall(function()
			return site:GetRoomPurposeIdByLocation(character:GetLocation())
		end)
		if purposeOk and purpose ~= nil and tostring(purpose) ~= "None" and tostring(purpose) ~= "" then
			return true
		end
	end
	local indoorOk, indoor = pcall(function()
		return character:IsIndoor()
	end)
	return indoorOk and indoor == true
end

local function prepareCleanHouse(order, character, siteId)
	local key = tostring(idValue(order.OrderInstanceId) or order.TemplateId)
	if preparedOrders[key] then
		return
	end
	local site = forEachSiteObject(siteId, function(object)
		local selection = tostring(object:GetObjectSelectionSetId() or "")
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
	end)
	if site == nil then
		return
	end
	pcall(function()
		site.ReservedSpawnDustyCount = 5
		site:SpawnDusty()
	end)
	preparedOrders[key] = true
end

local function setAtClient(character, inside)
	local workerId = idValue(character:GetEntityId())
	if inside then
		if job.buffTimer <= 0 then
			local _, problem = runCli("buff.add entity_id=" .. workerId .. " buff_id=" .. AT_CLIENT_BUFF)
			job.buffTimer = BUFF_REFRESH_SECONDS
			job.flagged = true
			return problem or "added"
		end
		return "holding"
	elseif job.flagged then
		runCli("buff.remove entity_id=" .. workerId .. " buff_id=" .. AT_CLIENT_BUFF)
		job.flagged = false
		job.buffTimer = 0
	end
	return "not-inside"
end

local function endJob()
	if job == nil then
		return
	end
	local character = findCharacter(job.worker)
	if character ~= nil then
		pcall(function()
			character:RevokeKnockDoorVisitSitePrivilege()
		end)
		if job.flagged then
			runCli("buff.remove entity_id=" .. idValue(job.worker) .. " buff_id=" .. AT_CLIENT_BUFF)
		end
	end
	clearMark()
	job = nil
end

local function activeOrder(character)
	local freelance = manager("FB2FreelanceManager")
	if freelance == nil then
		return nil
	end
	local ok, order = pcall(function()
		return freelance:GetActiveOrderInstance(character:GetEntityId())
	end)
	if not ok or order == nil then
		return nil
	end
	if tostring(order.TemplateId or ""):sub(1, 9) ~= "BC_Order_" then
		return nil
	end
	return order
end

local function updateJob(seconds)
	local character = possessedCharacter()
	local order = character and activeOrder(character)
	if order == nil then
		endJob()
		return
	end
	local key = tostring(idValue(order.OrderInstanceId) or order.TemplateId)
	if job ~= nil and job.key ~= key then
		endJob()
	end
	local siteId = clientSite(order)
	if job == nil and siteId == nil then
		if lastPlaceLog ~= "no-site" then
			print("[BlueCollar] Active job has no site. Spawn=" .. describe(order.ClientInfo and order.ClientInfo.SpawnSiteEntityId) .. " client=" .. describe(order.ClientInfo and order.ClientInfo.EntityId))
			lastPlaceLog = "no-site"
		end
		return
	end
	if job == nil then
		job = { key = key, worker = character:GetEntityId(), site = siteId, doorsOpen = false, flagged = false, buffTimer = 0, arrived = false }
		print("[BlueCollar] Job " .. tostring(order.TemplateId) .. " site=" .. describe(siteId))
		walkToSite(character, siteId)
	end
	if goSucceeded(character, order.TemplateId) and not job.arrived then
		local locatedOk, located = pcall(function()
			return character:GetLocatedSiteId()
		end)
		if locatedOk and validId(located) then
			job.site = located
		end
		job.arrived = true
		job.doorsOpen = false
	end
	local doorSite = job.site or siteId
	markSite(doorSite)
	if doorSite ~= nil and not job.doorsOpen then
		job.doorsOpen = unlockDoors(character, doorSite)
		if job.doorsOpen then
			print("[BlueCollar] Unlocked a door at " .. describe(doorSite))
		end
	end
	local inside = job.arrived and isAtSite(character, job.site) and inRoom(character, job.site)
	if inside and tostring(order.TemplateId):sub(1, 16) == "BC_Order_Cleaner" then
		prepareCleanHouse(order, character, siteId)
	end
	job.buffTimer = job.buffTimer - seconds
	logPlace(character, siteId, inside, setAtClient(character, inside))
end

---@param self table
---@param owner FB2TimeManager
function M.on_begin(self, owner)
	print("[BlueCollar] Job controller ready")
end

---@param self table
---@param owner FB2TimeManager
---@param dt number
function M.on_tick(self, owner, dt)
	local ok, problem = pcall(updateJob, dt or 0)
	if not ok then
		print("[BlueCollar] Job update failed: " .. tostring(problem))
	end
end

---@param self table
---@param owner FB2TimeManager
function M.on_end(self, owner)
	endJob()
end

return M
