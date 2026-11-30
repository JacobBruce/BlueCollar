-- Runs the active Blue Collar job: walks the worker to the client's home, unlocks its doors,
-- marks it on the minimap, and flags the worker while they are inside so the job's chores show.

local M = {}

local AT_CLIENT_BUFF = "BC_Buff_AtClientHome"
local BUFF_REFRESH_SECONDS = 10

local trackedSite = nil
local heldDoorSite = nil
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
	local idOk, entityId = pcall(function()
		return inzoi.FB2ControllerSystem.GetPossessEntityId()
	end)
	if idOk and validId(entityId) then
		local character = findCharacter(entityId)
		if character ~= nil then
			return character
		end
	end
	local controller = manager("FB2ControllerSystem")
	if controller ~= nil then
		local fieldOk, fieldId = pcall(function()
			return controller.PossessEntityId
		end)
		if fieldOk and validId(fieldId) then
			local character = findCharacter(fieldId)
			if character ~= nil then
				return character
			end
		end
		local cachedOk, cached = pcall(function()
			return controller.CachedPossessedCharacter
		end)
		if cachedOk and cached ~= nil then
			return cached
		end
	end
	return nil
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

local function spawnSite(info)
	if info ~= nil and validId(info.SpawnSiteEntityId) then
		return info.SpawnSiteEntityId
	end
	return nil
end

local function clientSite(order)
	-- The go-to-house task completes at the client's site. Delivery uses the
	-- recipient only as a second stop, and a Blue Collar job does not have one.
	local client = spawnSite(order.ClientInfo)
	if client ~= nil then
		return client
	end
	local person = order.ClientInfo
	if person == nil then
		return nil
	end
	local character = findCharacter(person.EntityId)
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

local function goCompleted(character, _templateId)
	local quest = component(character, "Quest", 53)
	local nativeOk, native = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Quest)
	end)
	if nativeOk and native ~= nil then
		quest = native
	end
	if quest == nil then
		return false
	end
	local found = false
	local function consider(id, element)
		local name = tostring(id):lower()
		if name:find("bc_mission_", 1, true) == nil then
			return
		end
		if name:sub(-3) ~= "_go" then
			found = true
		elseif element ~= nil and (element.IsSuccess or element.isSuccess) then
			found = true
		end
	end
	local ok = pcall(function()
		local history = quest.TodayQuestHistoryData
		if history ~= nil then
			for _, row in pairs(history) do
				local elements = row.HistoryElementMap or row.historyElementMap
				if elements ~= nil then
					for missionId, element in pairs(elements) do
						consider(missionId, element)
					end
				end
			end
		end
		local executing = quest.ExecutingQuestMap
		if executing ~= nil then
			for missionId, _ in pairs(executing) do
				consider(missionId, nil)
			end
		end
	end)
	return ok and found
end

local function siteDataId(siteEntityId)
	local entities = manager("FB2EntityManager")
	if entities == nil or not validId(siteEntityId) then
		return nil
	end
	local siteOk, site = pcall(function()
		return entities:FindSite(siteEntityId)
	end)
	if not siteOk or site == nil then
		return nil
	end
	local idOk, siteId = pcall(function()
		return site:GetSiteId()
	end)
	if idOk and siteId ~= nil then
		return tostring(siteId)
	end
	return nil
end

local function setDoorPrivilege(character, grant)
	local buffsOk, buffs = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Buff)
	end)
	if buffsOk and buffs ~= nil then
		pcall(function()
			if grant then
				buffs:AddBuff("Ignore_Door_Permission", nil, "None")
			else
				buffs:RemoveBuff("Ignore_Door_Permission")
			end
		end)
	end
	if grant then
		runCli("buff.add entity_id=" .. idValue(character:GetEntityId()) .. " buff_id=Ignore_Door_Permission")
	else
		runCli("buff.remove entity_id=" .. idValue(character:GetEntityId()) .. " buff_id=Ignore_Door_Permission")
	end
	local selfId = character:GetEntityId()
	local contextOk, context = pcall(function()
		return inzoi.FB2ScriptContext(selfId, selfId, inzoi.EB1ScriptReason.Job)
	end)
	local executeOk, execute = pcall(function()
		return inzoi.FB1Execute()
	end)
	if not contextOk or not executeOk or context == nil or execute == nil then
		return
	end
	execute.BaseObject = inzoi.EB1BaseObject.Self
	execute.Command = inzoi.EB1ExecuteType.SetDoorPrivilege
	execute.F1 = grant and 1 or 0
	execute.Prob = 1
	pcall(function()
		inzoi.FB2Script_Character.Execute_SetDoorPrivilege(context, execute)
	end)
end

local function revokeDoorPass(character)
	setDoorPrivilege(character, false)
end

local function indoorsAt(character, siteId)
	local indoorOk, indoor = pcall(function()
		return character:IsIndoor()
	end)
	if not indoorOk or not indoor then
		return false
	end
	local locatedOk, located = pcall(function()
		return character:GetLocatedSiteId()
	end)
	if locatedOk and validId(located) and validId(siteId) then
		return sameId(located, siteId)
	end
	return true
end

local function callOff(character, buffId)
	local buffsOk, buffs = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Buff)
	end)
	if buffsOk and buffs ~= nil then
		pcall(function()
			buffs:AddBuff(buffId, nil, "None")
		end)
	end
	runCli("buff.add entity_id=" .. idValue(character:GetEntityId()) .. " buff_id=" .. buffId)
	local freelance = manager("FB2FreelanceManager")
	if freelance ~= nil then
		pcall(function()
			freelance:TryCancelFreelanceOrderByEntityId(character:GetEntityId())
		end)
	end
	print("[BlueCollar] Job called off: " .. buffId)
end

local REPAIRS = {
	BC_Order_PlumbingSink = { "SinkBowl01" },
	BC_Order_PlumbingBath = { "Bath01" },
	BC_Order_PlumbingToilet = { "Toilet01" },
	BC_Order_PlumbingBoth = { "SinkBowl01", "Toilet01" },
	BC_Order_ElectricalFridge = { "Fridge01" },
	BC_Order_ElectricalPC = { "Computer01" },
	BC_Order_ElectricalTelevision = { "TV01" },
	BC_Order_ElectricalRange = { "KitchenRange01" },
	BC_Order_ElectricalBoth = { "TV01", "Fridge01" },
}

local function siteHas(siteId, wanted)
	local found = false
	forEachSiteObject(siteId, function(object)
		local selection = tostring(object:GetObjectSelectionSetId() or "")
		if wanted == "Vacuum" then
			if selection:find("Vacuum", 1, true) ~= nil then
				found = true
			end
		elseif selection == wanted then
			found = true
		end
	end)
	return found
end

local function requirementsMet(order, siteId)
	local template = tostring(order.TemplateId)
	if template:sub(1, 16) == "BC_Order_Cleaner" then
		return siteHas(siteId, "Vacuum")
	end
	local needed = REPAIRS[template]
	if needed == nil then
		return true
	end
	for _, selection in ipairs(needed) do
		if not siteHas(siteId, selection) then
			return false
		end
	end
	return true
end

local function blankLot(siteName)
	if siteName == nil then
		return false
	end
	if siteName == "RedCity_Residence_Free04" then
		return true
	end
	return tostring(siteName):find("Empty", 1, true) ~= nil
end

local function prepareRepair(order, character, siteId)
	local needed = REPAIRS[tostring(order.TemplateId)]
	if needed == nil then
		return
	end
	local key = tostring(idValue(order.OrderInstanceId) or order.TemplateId) .. ":repair"
	if preparedOrders[key] then
		return
	end
	local broken = {}
	forEachSiteObject(siteId, function(object)
		local selection = tostring(object:GetObjectSelectionSetId() or "")
		local wanted = false
		for _, name in ipairs(needed) do
			if selection == name and not broken[name] then
				wanted = true
			end
		end
		if not wanted then
			return
		end
		local state = component(object, "State", 12)
		if state ~= nil then
			state:ChangeState("Broken", "Broken", character:GetEntityId())
			broken[selection] = true
		end
	end)
	preparedOrders[key] = true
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

local function addBuffNow(character, buffId)
	local buffsOk, buffs = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Buff)
	end)
	if buffsOk and buffs ~= nil then
		local added = pcall(function()
			buffs:AddBuff(buffId, nil, "None")
		end)
		if added then
			return nil
		end
	end
	local _, problem = runCli("buff.add entity_id=" .. idValue(character:GetEntityId()) .. " buff_id=" .. buffId)
	return problem
end

local function removeBuffNow(character, buffId)
	local buffsOk, buffs = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Buff)
	end)
	if buffsOk and buffs ~= nil then
		pcall(function()
			buffs:RemoveBuff(buffId)
		end)
	end
	runCli("buff.remove entity_id=" .. idValue(character:GetEntityId()) .. " buff_id=" .. buffId)
end

local function setAtClient(character, inside)
	if inside then
		if job.buffTimer <= 0 then
			local problem = addBuffNow(character, AT_CLIENT_BUFF)
			job.buffTimer = BUFF_REFRESH_SECONDS
			job.flagged = true
			return problem or "added"
		end
		return "holding"
	elseif job.flagged then
		removeBuffNow(character, AT_CLIENT_BUFF)
		job.flagged = false
		job.buffTimer = 0
	end
	return "not-inside"
end

local reported = {}

local function report(key, message)
	if reported[key] then
		return
	end
	reported[key] = true
	print("[BlueCollar] " .. message)
end

local function endJob()
	if job == nil then
		return
	end
	local character = findCharacter(job.worker)
	if character ~= nil then
		if job.site ~= nil then
			heldDoorSite = job.site
		end
		if job.flagged then
			removeBuffNow(character, AT_CLIENT_BUFF)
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
	if character == nil then
		report("no-character", "The player character was not found")
		endJob()
		return
	end
	local order = activeOrder(character)
	if order == nil then
		if heldDoorSite ~= nil and not indoorsAt(character, heldDoorSite) then
			revokeDoorPass(character)
			heldDoorSite = nil
		end
		endJob()
		return
	end
	local key = tostring(idValue(order.OrderInstanceId) or order.TemplateId)
	if job ~= nil and job.key ~= key then
		endJob()
	end
	local siteId = clientSite(order)
	if job == nil then
		job = { key = key, worker = character:GetEntityId(), site = siteId, flagged = false, buffTimer = 0, checked = false, doorGranted = false }
		local clientSpawn = order.ClientInfo and order.ClientInfo.SpawnSiteEntityId
		local recipientSpawn = order.RecipientInfo and order.RecipientInfo.SpawnSiteEntityId
		print("[BlueCollar] Job " .. tostring(order.TemplateId) .. " using=" .. describe(siteId) .. " clientSite=" .. describe(clientSpawn) .. " recipientSite=" .. describe(recipientSpawn))
		local homeOk, homeId = pcall(function()
			return character:GetHomeSiteEntityId(false)
		end)
		if not homeOk or not validId(homeId) then
			homeOk, homeId = pcall(function()
				return character:GetBoundSiteId()
			end)
		end
		if homeOk and sameId(homeId, siteId) then
			job.checked = true
			callOff(character, "BC_Buff_PrankJob")
		elseif siteId ~= nil then
			walkToSite(character, siteId)
		end
	end
	markSite(siteId)
	local locatedOk, located = pcall(function()
		return character:GetLocatedSiteId()
	end)
	if not job.doorGranted and locatedOk and sameId(located, siteId) then
		setDoorPrivilege(character, true)
		job.doorGranted = true
	end
	local arrived = goCompleted(character, order.TemplateId)
	if arrived and not job.checked then
		job.checked = true
		local siteName = siteDataId(siteId)
		if not requirementsMet(order, siteId) then
			if blankLot(siteName) then
				callOff(character, "BC_Buff_WrongAddress")
			else
				callOff(character, "BC_Buff_ChangedMind")
			end
		end
	end
	local atClient = arrived and indoorsAt(character, siteId) and requirementsMet(order, siteId)
	if atClient and tostring(order.TemplateId):sub(1, 16) == "BC_Order_Cleaner" then
		prepareCleanHouse(order, character, siteId)
	end
	if atClient then
		prepareRepair(order, character, siteId)
	end
	job.buffTimer = job.buffTimer - seconds
	logPlace(character, siteId, atClient, setAtClient(character, atClient))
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
