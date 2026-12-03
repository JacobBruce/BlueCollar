-- Runs the active Blue Collar job: walks the worker to the client's home, unlocks its doors,
-- marks it on the minimap, and flags the worker while they are inside so the job's chores show.

local M = {}

local AT_CLIENT_BUFF = "BC_Buff_AtClientHome"
local BUFF_REFRESH_SECONDS = 10

local trackedSite = nil
local heldDoorSite = nil
local preparedOrders = {}
local job = nil
local CLEAN_REVIEW = {
	BC_Order_CleanerQuick = 3,
	BC_Order_CleanerStandard = 4,
	BC_Order_CleanerDeep = 5,
	BC_Order_CleanerFull = 6,
}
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
	return value ~= nil and value > 0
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
	-- The address on the card is the client's home. SpawnSiteEntityId is only
	-- where the client was standing, which can be a different lot.
	local person = order.ClientInfo
	if person ~= nil then
		local character = findCharacter(person.EntityId)
		if character ~= nil then
			local ok, home = pcall(function()
				return character:GetHomeSiteEntityId(false)
			end)
			if ok and validId(home) then
				return home
			end
		end
	end
	return spawnSite(order.ClientInfo)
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

local siteDataId

local function clearMark(character)
	if trackedSite ~= nil then
		local minimap = manager("FB2MinimapManager")
		if minimap ~= nil then
			pcall(function()
				minimap:RemoveTrackedEntity(trackedSite)
			end)
		end
	end
	trackedSite = nil
end

local function markSite(character, siteId)
	if sameId(siteId, trackedSite) then
		return
	end
	clearMark(character)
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

function siteDataId(siteEntityId)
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

local function outerDoor(siteId)
	local found = nil
	forEachSiteObject(siteId, function(object, objectId)
		if found ~= nil then
			return
		end
		local selection = tostring(object:GetObjectSelectionSetId() or ""):lower()
		if selection:find("door", 1, true) == nil or selection:find("bell", 1, true) ~= nil then
			return
		end
		local outer = false
		local ok = pcall(function()
			outer = object:CheckIsOuterGroundZone() == true
		end)
		if ok and outer then
			found = objectId
		end
	end)
	return found
end

local report

local doorMode = nil

local function legacyDoorPass(character, grant)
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

local function doorAllows(character, doorId)
	local entities = manager("FB2EntityManager")
	if entities == nil or not validId(doorId) then
		return false
	end
	local allowed = false
	local ok = pcall(function()
		local door = entities:FindGameObject(doorId)
		if door ~= nil then
			allowed = door:CheckPermission(character:GetEntityId(), false) == true
		end
	end)
	return ok and allowed
end

local function setDoorPrivilege(character, grant, siteId)
	if not grant then
		pcall(function()
			character:RevokeKnockDoorVisitSitePrivilege()
		end)
		legacyDoorPass(character, false)
		doorMode = nil
		return true
	end
	if not validId(siteId) then
		return false
	end
	local doorId = outerDoor(siteId)
	if not validId(doorId) then
		return false
	end
	if doorMode ~= "legacy" then
		local granted = pcall(function()
			character:GrantKnockDoorVisitSitePrivilege(doorId, siteId)
		end)
		if granted and doorAllows(character, doorId) then
			doorMode = "guest"
			report("guest-on-" .. tostring(idValue(siteId)), "Guest pass granted at the outer door of " .. tostring(siteDataId(siteId)))
			return true
		end
		pcall(function()
			character:RevokeKnockDoorVisitSitePrivilege()
		end)
	end
	legacyDoorPass(character, true)
	if doorMode ~= "legacy" then
		report("door-legacy-" .. tostring(idValue(siteId)), "Guest pass was not accepted at " .. tostring(siteDataId(siteId)) .. ", so the door unlock is being used")
	end
	doorMode = "legacy"
	return true
end

local function revokeDoorPass(character)
	setDoorPrivilege(character, false)
end

local function characterLocation(character)
	local ok, location = pcall(function()
		return character:GetLocation()
	end)
	if ok then
		return location
	end
	return nil
end

local function findSite(siteId)
	local entities = manager("FB2EntityManager")
	if entities == nil or not validId(siteId) then
		return nil
	end
	local ok, site = pcall(function()
		return entities:FindSite(siteId)
	end)
	if ok then
		return site
	end
	return nil
end

local function standingAt(character, siteId)
	if not validId(siteId) then
		return false
	end
	local locatedOk, located = pcall(function()
		return character:GetLocatedSiteId()
	end)
	if locatedOk and sameId(located, siteId) then
		return true
	end
	local site = findSite(siteId)
	local location = characterLocation(character)
	if site == nil or location == nil then
		return false
	end
	local insideOk, inside = pcall(function()
		return site:IsIn(location)
	end)
	if insideOk and inside then
		return true
	end
	-- IsIn2D's second argument is a scale of the lot, not a distance. A small scale
	-- still covers the door on the lot line without treating the street as the house.
	local marginOk, margin = pcall(function()
		return site:IsIn2D(location, 1.05)
	end)
	return marginOk and margin == true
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
	if locatedOk and sameId(located, siteId) then
		return true
	end
	local site = findSite(siteId)
	local location = characterLocation(character)
	if site == nil or location == nil then
		return false
	end
	local insideOk, inside = pcall(function()
		return site:IsIn(location)
	end)
	return insideOk and inside == true
end

local function callOff(character, buffId, order)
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
		local cancelled = false
		pcall(function()
			cancelled = freelance:TryCancelFreelanceOrderByEntityId(character:GetEntityId())
		end)
		if not cancelled and order ~= nil then
			pcall(function()
				freelance:TryCancelFreelanceOrderByInstanceId(order.OrderInstanceId)
			end)
		end
	end
	print("[BlueCollar] Job called off: " .. buffId)
end

local REPAIRS = {
	BC_Order_PlumbingSink = { "SinkBowl01" },
	BC_Order_PlumbingBath = { "Bath" },
	BC_Order_PlumbingToilet = { "Toilet01" },
	BC_Order_PlumbingBoth = { "SinkBowl01", "Toilet01" },
	BC_Order_ElectricalFridge = { "Fridge" },
	BC_Order_ElectricalPC = { "Computer" },
	BC_Order_ElectricalTelevision = { "TV" },
	BC_Order_ElectricalRange = { "Range" },
	BC_Order_ElectricalBoth = { "TV", "Fridge" },
}

local function selectionMatches(selection, wanted)
	if wanted == "Fridge" then
		return selection:find("Fridge", 1, true) ~= nil and selection:find("IceCream", 1, true) == nil
	end
	if wanted == "TV" then
		local name = selection:lower()
		if name:find("tvtable", 1, true) ~= nil or name:find("tvstand", 1, true) ~= nil then
			return false
		end
		if name:find("stanby", 1, true) ~= nil then
			return false
		end
		return name:find("tv", 1, true) ~= nil
			or name:find("oled", 1, true) ~= nil
			or name:find("television", 1, true) ~= nil
	end
	if wanted == "Range" then
		return selection == "KitchenRange01" or selection == "Induction01"
	end
	if wanted == "Computer" then
		return selection:find("Computer", 1, true) ~= nil and selection:find("Desk", 1, true) == nil
	end
	if wanted == "Bath" then
		return selection:find("Bath", 1, true) ~= nil and selection:find("Baby", 1, true) == nil
	end
	if wanted == "CleanTool" then
		-- Clean Surroundings plays a different animation for a vacuum, a broom, or a mop.
		return selection:find("Vacuum", 1, true) ~= nil
			or selection:find("Broom", 1, true) ~= nil
			or selection:find("Mop", 1, true) ~= nil
	end
	return selection == wanted
end

local function siteHas(siteId, wanted)
	local found = false
	forEachSiteObject(siteId, function(object)
		local selection = tostring(object:GetObjectSelectionSetId() or "")
		if selectionMatches(selection, wanted) then
			found = true
		end
	end)
	return found
end

local function requirementsMet(order, siteId)
	local template = tostring(order.TemplateId)
	if template:sub(1, 16) == "BC_Order_Cleaner" then
		return siteHas(siteId, "CleanTool")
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

local function objectIsBroken(object)
	local state = component(object, "State", 12)
	if state == nil then
		return nil
	end
	local ok, inside = pcall(function()
		return state:IsInState("Broken", "Broken") or state:HasState("Broken", "Broken")
	end)
	if ok and inside ~= nil then
		return inside == true
	end
	local group, stateId = "", ""
	ok = pcall(function()
		group = tostring(state:GetCurrentStateGroupId() or "")
		stateId = tostring(state:GetCurrentStateId() or "")
	end)
	if not ok then
		return nil
	end
	return group == "Broken" or stateId == "Broken"
end

local REPAIR_TAG = {
	SinkBowl01 = "BC_Repair_Sink",
	Bath = "BC_Repair_Bath",
	Toilet01 = "BC_Repair_Toilet",
	Fridge = "BC_Repair_Fridge",
	Computer = "BC_Repair_PC",
	TV = "BC_Repair_Television",
	Range = "BC_Repair_Range",
}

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
	local held = {}
	if job.repairTargets ~= nil then
		for _, item in ipairs(job.repairTargets) do
			held[item.tag] = true
		end
	end
	for _, name in ipairs(needed) do
		if held[REPAIR_TAG[name]] then
			broken[name] = true
		end
	end
	forEachSiteObject(siteId, function(object, objectId)
		local selection = tostring(object:GetObjectSelectionSetId() or "")
		local matched = nil
		for _, name in ipairs(needed) do
			if selectionMatches(selection, name) and not broken[name] then
				matched = name
			end
		end
		if matched == nil then
			return
		end
		if job.repairTargets ~= nil then
			for _, item in ipairs(job.repairTargets) do
				if sameId(item.id, objectId) then
					return
				end
			end
		end
		local state = component(object, "State", 12)
		if state == nil then
			return
		end
		-- A loaded game already restored this. Calling the break again replays the spark effect.
		if objectIsBroken(object) ~= true then
			state:ChangeState("Broken", "Broken", character:GetEntityId())
		end
		if objectIsBroken(object) ~= true then
			return
		end
		broken[matched] = true
		job.repairTargets = job.repairTargets or {}
		local tracked = false
		for _, item in ipairs(job.repairTargets) do
			if sameId(item.id, objectId) then
				tracked = true
			end
		end
		if not tracked then
			job.repairTargets[#job.repairTargets + 1] = {
				id = objectId,
				tag = REPAIR_TAG[matched],
				age = 0,
				checkTimer = 2,
				passes = 0,
				credited = false,
			}
		end
	end)
	local found = 0
	for _ in pairs(broken) do
		found = found + 1
	end
	if found >= #needed then
		preparedOrders[key] = true
	end
end

local TAG_MISSIONS = {
	BC_Repair_Fridge = { "BC_Mission_ElectricalFridge_Step1", "BC_Mission_ElectricalBoth_Step2" },
	BC_Repair_Television = { "BC_Mission_ElectricalTelevision_Step1", "BC_Mission_ElectricalBoth_Step1" },
	BC_Repair_PC = { "BC_Mission_ElectricalPC_Step1" },
	BC_Repair_Range = { "BC_Mission_ElectricalRange_Step1" },
	BC_Repair_Sink = { "BC_Mission_PlumbingSink_Step1", "BC_Mission_PlumbingBoth_Step1" },
	BC_Repair_Bath = { "BC_Mission_PlumbingBath_Step1" },
	BC_Repair_Toilet = { "BC_Mission_PlumbingToilet_Step1", "BC_Mission_PlumbingBoth_Step2" },
}

local function missionListed(tag, missionId)
	local missions = TAG_MISSIONS[tag]
	if missions == nil then
		return false
	end
	local name = tostring(missionId)
	for _, missionDtId in ipairs(missions) do
		if name == missionDtId or name:find(missionDtId, 1, true) ~= nil then
			return true
		end
	end
	return false
end

local function questComponent(character)
	local quest = component(character, "Quest", 53)
	local nativeOk, native = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Quest)
	end)
	if nativeOk and native ~= nil then
		return native
	end
	return quest
end

local function missionComponentOf(character)
	local mission = component(character, "Mission", 45)
	local nativeOk, native = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Mission)
	end)
	if nativeOk and native ~= nil then
		return native
	end
	return mission
end

local function setRepairCount(character, tag, count, objectId)
	local mission = missionComponentOf(character)
	if mission ~= nil then
		pcall(function()
			local map = mission:GetMissionMap()
			if map == nil then
				return
			end
			for _, state in pairs(map) do
				if state ~= nil and missionListed(tag, state.MissionDtId) and state.bIsActive and not state.bIsFinished then
					local conditions = state.ConditionStates
					if conditions ~= nil then
						for _, conditionState in pairs(conditions) do
							if conditionState ~= nil and conditionState.GoalCount ~= nil then
								conditionState.CurrentCount = count == "goal" and conditionState.GoalCount or 0
							end
						end
					end
				end
			end
		end)
		if count == "goal" then
			pcall(function()
				mission:OnFinishInteractionBagTag(tag, objectId or character:GetEntityId())
			end)
		end
	end
	local quest = questComponent(character)
	if quest == nil then
		return
	end
	pcall(function()
		local history = quest.TodayQuestHistoryData
		if history == nil then
			return
		end
		for _, row in pairs(history) do
			local elements = row.HistoryElementMap or row.historyElementMap
			if elements ~= nil then
				for missionId, element in pairs(elements) do
					if element ~= nil and (element.IsActive or element.isActive) and missionListed(tag, missionId) then
						local conditions = element.ConditionDatas or element.conditionDatas
						if conditions ~= nil then
							for _, conditionState in pairs(conditions) do
								if conditionState ~= nil and conditionState.GoalCount ~= nil then
									conditionState.CurrentCount = count == "goal" and conditionState.GoalCount or 0
								end
							end
						end
					end
				end
			end
		end
	end)
end

local REPAIR_DONE_BUFF = {
	BC_Repair_Sink = "BC_Buff_RepairDone_Sink",
	BC_Repair_Bath = "BC_Buff_RepairDone_Bath",
	BC_Repair_Toilet = "BC_Buff_RepairDone_Toilet",
	BC_Repair_Television = "BC_Buff_RepairDone_Television",
	BC_Repair_PC = "BC_Buff_RepairDone_PC",
	BC_Repair_Range = "BC_Buff_RepairDone_Range",
	BC_Repair_Fridge = "BC_Buff_RepairDone_Fridge",
}

local function creditRepair(character, tag, objectId)
	setRepairCount(character, tag, "goal", objectId)
	print("[BlueCollar] Repair step finished for " .. tostring(tag))
end

local function prepareCleanHouse(order, character, siteId)
	local key = tostring(idValue(order.OrderInstanceId) or order.TemplateId)
	if preparedOrders[key] then
		return
	end
	local seen = 0
	local site = forEachSiteObject(siteId, function(object)
		seen = seen + 1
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
	if site == nil or seen == 0 then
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

function report(key, message)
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
	clearMark(character)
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

local function playerHome(character)
	local ok, homeId = pcall(function()
		return character:GetHomeSiteEntityId(false)
	end)
	if ok and validId(homeId) then
		return homeId
	end
	ok, homeId = pcall(function()
		return character:GetBoundSiteId()
	end)
	if ok and validId(homeId) then
		return homeId
	end
	return nil
end

local function samePlace(left, right)
	if sameId(left, right) then
		return true
	end
	local leftName = siteDataId(left)
	local rightName = siteDataId(right)
	return leftName ~= nil and leftName == rightName
end

local function ownHomeJob(character, siteId, spawnId)
	local home = playerHome(character)
	if home == nil then
		return false
	end
	return samePlace(home, siteId) or samePlace(home, spawnId)
end

local function buffComponent(character)
	local nativeOk, native = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Buff)
	end)
	if nativeOk and native ~= nil then
		return native
	end
	return nil
end

local function hasBuff(character, buffId)
	local buffs = buffComponent(character)
	if buffs == nil then
		return false
	end
	local ok, has = pcall(function()
		return buffs:HasBuff(buffId)
	end)
	return ok and has == true
end

local function latestCleanStep(character, template)
	local needle = ("bc_mission_" .. template:sub(10) .. "_step"):lower()
	local bestTick = -1
	local success = false
	local quest = component(character, "Quest", 53)
	local nativeOk, native = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Quest)
	end)
	if nativeOk and native ~= nil then
		quest = native
	end
	if quest == nil then
		return false, -1
	end
	pcall(function()
		local history = quest.TodayQuestHistoryData
		if history == nil then
			return
		end
		for _, row in pairs(history) do
			local elements = row.HistoryElementMap or row.historyElementMap
			if elements ~= nil then
				for missionId, element in pairs(elements) do
					local name = tostring(missionId):lower()
					if name:find(needle, 1, true) ~= nil and element ~= nil then
						local tick = tonumber(element.EndTick or element.endTick) or 0
						if tick >= bestTick then
							bestTick = tick
							success = element.IsSuccess == true or element.isSuccess == true
						end
					end
				end
			end
		end
	end)
	return success, bestTick
end

local reviewQueue = {}

local function gameMinute()
	local time = manager("FB2TimeManager")
	if time == nil then
		return nil
	end
	local ok, day, hour, minute = pcall(function()
		return time:GetDay(), time:GetHour(), time:GetMinute()
	end)
	if not ok then
		return nil
	end
	return (tonumber(day) or 0) * 1440 + (tonumber(hour) or 0) * 60 + (tonumber(minute) or 0)
end

local function houseworkLevel(character)
	local skill = component(character, "Skill", 34)
	local nativeOk, native = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Skill)
	end)
	if nativeOk and native ~= nil then
		skill = native
	end
	if skill == nil then
		return nil
	end
	local ok, level = pcall(function()
		return skill:GetSkillLevel("Housework")
	end)
	if ok then
		return tonumber(level)
	end
	return nil
end

local function addCurrency(character, currencyId, amount)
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
	execute.Command = inzoi.EB1ExecuteType.AddCurrency
	execute.S1 = currencyId
	execute.F1 = amount
	execute.Prob = 1
	pcall(function()
		inzoi.FB2Script_Currency.Execute_AddCurrency(context, execute)
	end)
end

local function giveCleanReview(character, template)
	local needed = CLEAN_REVIEW[template]
	if needed == nil then
		return false
	end
	local now = gameMinute()
	addBuffNow(character, "BC_Buff_CleanReview_" .. tostring(needed))
	if now == nil then
		print("[BlueCollar] Cleaning review clock was not readable")
		return false
	end
	reviewQueue[#reviewQueue + 1] = { at = now + 120, level = needed, worker = character:GetEntityId() }
	print("[BlueCollar] Cleaning review scheduled in 2 hours. Housework line is " .. tostring(needed) .. ". Queue has " .. tostring(#reviewQueue))
	return true
end

local function deliverReview(character, review)
	local worker = findCharacter(review.worker) or character
	if worker == nil then
		return false
	end
	local level = houseworkLevel(worker)
	print("[BlueCollar] Cleaning review delivered. Housework=" .. tostring(level) .. " needs=" .. tostring(review.level))
	if level ~= nil and level < review.level then
		addBuffNow(worker, "BC_Buff_CleanUnhappy")
		addCurrency(worker, "Mew", -100)
	else
		addBuffNow(worker, "BC_Buff_CleanPleased")
	end
	return true
end

local function settleReview(character)
	if #reviewQueue == 0 then
		return
	end
	local now = gameMinute()
	if now == nil then
		return
	end
	local waiting = {}
	for _, review in ipairs(reviewQueue) do
		if now < review.at or not deliverReview(character, review) then
			waiting[#waiting + 1] = review
		end
	end
	reviewQueue = waiting
end

local function noteSuccessRating(character)
	local career = component(character, "Career", 60)
	local nativeOk, native = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Career)
	end)
	if nativeOk and native ~= nil then
		career = native
	end
	if career == nil then
		return
	end
	local ok, stats = pcall(function()
		return career:GetStatistics()
	end)
	if not ok or stats == nil then
		print("[BlueCollar] Freelance statistics were not readable")
		return
	end
	local completed = tonumber(stats.TotalCompletedOrders) or 0
	local old = tonumber(stats.AverageRating) or 0
	local updated = (old * completed + 1) / (completed + 1)
	pcall(function()
		stats.AverageRating = updated
	end)
	pcall(function()
		career.Statistics.AverageRating = updated
	end)
	print(string.format("[BlueCollar] Rating %.2f -> %.2f across %d completed orders", old, updated, completed + 1))
end

local cleanVisit = nil

local function noteCleanSignal(character)
	if job ~= nil and CLEAN_REVIEW[job.template] ~= nil then
		if cleanVisit == nil or cleanVisit.template ~= job.template or cleanVisit.key ~= job.key then
			removeBuffNow(character, "BC_Buff_CleanStepDone")
			cleanVisit = {key = job.key, template = job.template, calledOff = false, finished = false, left = 5}
		end
		cleanVisit.calledOff = job.calledOff == true
	end
	if not hasBuff(character, "BC_Buff_CleanStepDone") then
		return
	end
	removeBuffNow(character, "BC_Buff_CleanStepDone")
	if cleanVisit ~= nil and not cleanVisit.calledOff then
		cleanVisit.finished = true
		print("[BlueCollar] Final cleaning task finished")
	end
end

local function updateJob(seconds)
	local character = possessedCharacter()
	if character ~= nil then
		settleReview(character)
	end
	if character == nil then
		report("no-character", "The player character was not found")
		endJob()
		return
	end
	local order = activeOrder(character)
	if order == nil then
		local indoorOk, indoor = pcall(function()
			return character:IsIndoor()
		end)
		-- Keep the pass until they walk outside. Taking it at the moment the job ends locks them in.
		if heldDoorSite ~= nil and indoorOk and indoor == true then
			setDoorPrivilege(character, true, heldDoorSite)
		elseif heldDoorSite ~= nil then
			revokeDoorPass(character)
			heldDoorSite = nil
		end
		noteCleanSignal(character)
		if cleanVisit ~= nil then
			if cleanVisit.finished and not cleanVisit.calledOff then
				giveCleanReview(character, cleanVisit.template)
				noteSuccessRating(character)
				cleanVisit = nil
			else
				cleanVisit.left = cleanVisit.left - seconds
				if cleanVisit.left <= 0 or cleanVisit.calledOff then
					cleanVisit = nil
				end
			end
		end
		if job ~= nil and not job.calledOff and job.credited then
			noteSuccessRating(character)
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
		local _, stepTick = latestCleanStep(character, tostring(order.TemplateId))
		job = {
			key = key,
			worker = character:GetEntityId(),
			site = siteId,
			template = tostring(order.TemplateId),
			flagged = false,
			buffTimer = 0,
			checked = false,
			doorGranted = false,
			calledOff = false,
			worked = false,
			stepTick = stepTick,
		}
		local clientSpawn = order.ClientInfo and order.ClientInfo.SpawnSiteEntityId
		local recipientSpawn = order.RecipientInfo and order.RecipientInfo.SpawnSiteEntityId
		print("[BlueCollar] Job " .. tostring(order.TemplateId) .. " using=" .. describe(siteId) .. " clientSite=" .. describe(clientSpawn) .. " recipientSite=" .. describe(recipientSpawn) .. " home=" .. describe(playerHome(character)))
		if ownHomeJob(character, siteId, clientSpawn) then
			job.checked = true
			job.calledOff = true
			callOff(character, "BC_Buff_PrankJob", order)
		end
	end
	if job.calledOff then
		local freelance = manager("FB2FreelanceManager")
		if freelance ~= nil then
			pcall(function()
				freelance:TryCancelFreelanceOrderByEntityId(character:GetEntityId())
			end)
			pcall(function()
				freelance:TryCancelFreelanceOrderByInstanceId(order.OrderInstanceId)
			end)
		end
		return
	end
	markSite(character, siteId)
	local spawnId = spawnSite(order.ClientInfo)
	local onSite = standingAt(character, siteId) or standingAt(character, spawnId)
	local activeSite = standingAt(character, siteId) and siteId or (standingAt(character, spawnId) and spawnId or siteId)
	local indoorOk, indoor = pcall(function()
		return character:IsIndoor()
	end)
	local stillInside = indoorOk and indoor == true
	local doorSite = onSite and validId(activeSite) and activeSite or (validId(siteId) and siteId or spawnId)
	if (onSite or goCompleted(character, order.TemplateId)) and validId(doorSite) then
		job.away = 0
		job.doorTimer = (job.doorTimer or 0) - seconds
		if not job.doorGranted or job.doorTimer <= 0 then
			if setDoorPrivilege(character, true, doorSite) then
				job.doorGranted = true
				job.doorTimer = 2
				heldDoorSite = doorSite
			end
		end
	elseif job.doorGranted and not stillInside then
		revokeDoorPass(character)
		job.doorGranted = false
		heldDoorSite = nil
	end
	local arrived = goCompleted(character, order.TemplateId)
	-- Only the job house. Being indoors somewhere else, including at home, is not this site.
	if onSite then
		if tostring(order.TemplateId):sub(1, 16) == "BC_Order_Cleaner" and stillInside then
			prepareCleanHouse(order, character, activeSite)
		end
		prepareRepair(order, character, activeSite)
	end
	if onSite and not job.checked then
		local seen = 0
		forEachSiteObject(activeSite, function()
			seen = seen + 1
		end)
		local siteName = siteDataId(activeSite)
		if seen == 0 then
			job.emptyWait = (job.emptyWait or 0) + seconds
			if job.emptyWait >= 1 then
				job.checked = true
				job.calledOff = true
				callOff(character, "BC_Buff_WrongAddress", order)
			end
		elseif seen > 0 and not requirementsMet(order, activeSite) then
			job.missingWait = (job.missingWait or 0) + seconds
			if job.missingWait >= 1 then
				job.checked = true
				job.calledOff = true
				local names = {}
				forEachSiteObject(activeSite, function(object)
					if #names < 8 then
						names[#names + 1] = tostring(object:GetObjectSelectionSetId() or "")
					end
				end)
				print("[BlueCollar] Required object missing at " .. tostring(siteName) .. " after " .. tostring(seen) .. " objects. Sample: " .. table.concat(names, ", "))
				callOff(character, "BC_Buff_ChangedMind", order)
			end
		else
			job.missingWait = 0
			if seen > 0 and requirementsMet(order, activeSite) then
				job.checked = true
			end
		end
	end
	local atClient = arrived and (indoorsAt(character, siteId) or indoorsAt(character, spawnId))
	noteCleanSignal(character)
	if job.repairTargets ~= nil then
		for _, item in ipairs(job.repairTargets) do
			if not item.cleared then
				setRepairCount(character, item.tag, 0)
				item.cleared = true
			end
		end
		for tag, buffId in pairs(REPAIR_DONE_BUFF) do
			if hasBuff(character, buffId) then
				for _, item in ipairs(job.repairTargets) do
					if not item.credited and item.tag == tag then
						item.credited = true
						job.credited = true
						creditRepair(character, item.tag, item.id)
						print("[BlueCollar] Repair counted when the repair action finished: " .. tostring(item.tag))
						break
					end
				end
				local buffs = buffComponent(character)
				if buffs ~= nil then
					pcall(function()
						buffs:RemoveBuff(buffId)
					end)
				end
			end
		end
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
