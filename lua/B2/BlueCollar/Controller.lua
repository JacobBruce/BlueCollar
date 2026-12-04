-- Runs the active Blue Collar job: walks the worker to the client's home, unlocks its doors,
-- marks it on the minimap, and flags the worker while they are inside so the job's chores show.

local M = {}

local AT_CLIENT_BUFF = "BC_Buff_AtClientHome"
local BUFF_REFRESH_SECONDS = 10

local trackedSite = nil
-- The door pass kept after a job ends so the worker is not locked in: { site, worker, timer }.
local heldDoor = nil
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

-- Entity ids handed to Lua are often references into native memory: an order's fields, or a lot's
-- object list (GetObjects returns a reference to the array). Kept past the current update they can
-- point at freed memory once the order ends or the list changes, and the game crashes reading
-- them. A site's own id lives as long as the site, which is the whole game, so job sites are kept
-- as that. Object ids are kept as plain numbers and looked up again when needed.
local function stableSiteId(siteId)
	if not validId(siteId) then
		return nil
	end
	local entities = manager("FB2EntityManager")
	if entities == nil then
		return nil
	end
	local ok, stable = pcall(function()
		local site = entities:FindSite(siteId)
		return site and site:GetEntityId() or nil
	end)
	if ok and validId(stable) then
		return stable
	end
	return nil
end

local function spawnSite(info)
	if info ~= nil and validId(info.SpawnSiteEntityId) then
		return info.SpawnSiteEntityId
	end
	return nil
end

-- The job house. The listing's client is a random Zoi placed on a random home lot
-- (ClientInfo S2 = TPO_Site_Home), so SpawnSiteEntityId is the address on the listing and the
-- lot the "go to the client" step checks. The client's own home can be anywhere else, so it is
-- only a fallback for when no spawn lot was recorded.
local function clientSite(order)
	local spawned = spawnSite(order.ClientInfo)
	local listed = stableSiteId(spawned) or spawned
	if listed ~= nil then
		return listed
	end
	local person = order.ClientInfo
	if person ~= nil then
		local character = findCharacter(person.EntityId)
		if character ~= nil then
			local ok, home = pcall(function()
				return character:GetHomeSiteEntityId(false)
			end)
			if ok and validId(home) then
				return stableSiteId(home) or home
			end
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

local siteDataId

-- How often the world map marker is resent while a job runs. The map has one freelance marker
-- slot, and the game's own freelance handling can take it back.
local MARKER_REFRESH_SECONDS = 3
local markerTimer = 0

-- Client commands (the world map marker, the listing hours) are run by B1/BlueCollar/Client.lua.
local function sendToClient(character, messageType, content)
	if character == nil then
		return
	end
	pcall(function()
		inzoi.message.send_to_client(character:GetEntityId(), messageType, content or "")
	end)
end

local function clearMark(character)
	if trackedSite ~= nil then
		local minimap = manager("FB2MinimapManager")
		if minimap ~= nil then
			pcall(function()
				minimap:RemoveTrackedEntity(trackedSite)
			end)
		end
		sendToClient(character, "bc_marker_clear")
	end
	trackedSite = nil
	markerTimer = 0
end

local function markSite(character, siteId, seconds)
	if not sameId(siteId, trackedSite) then
		clearMark(character)
		local minimap = manager("FB2MinimapManager")
		if minimap ~= nil then
			pcall(function()
				minimap:AddTrackedEntity(siteId, inzoi.EB1MinimapMarkColorType.FreelanceTarget)
			end)
		end
		trackedSite = siteId
		markerTimer = 0
	end
	markerTimer = markerTimer - (seconds or 0)
	if markerTimer > 0 then
		return
	end
	markerTimer = MARKER_REFRESH_SECONDS
	local name = siteDataId(siteId)
	if name ~= nil then
		sendToClient(character, "bc_marker", name)
	end
end

-- The mission the order is on now, e.g. "BC_Mission_PlumbingSink_Step1". Empty when unreadable.
local function currentMission(order)
	local ok, value = pcall(function()
		return order.CurrentMissionDtId
	end)
	if ok and value ~= nil then
		local name = tostring(value)
		if name ~= "None" then
			return name
		end
	end
	return ""
end

-- True once this order's "go to the client" step is done.
-- Only this order counts: today's history also holds earlier Blue Collar jobs.
local function goCompleted(character, order)
	local prefix = ("bc_mission_" .. tostring(order.TemplateId):sub(10) .. "_"):lower()
	local current = currentMission(order):lower()
	if current:find(prefix, 1, true) == 1 then
		return current:sub(-3) ~= "_go"
	end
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
	local startedOk, started = pcall(function()
		return tonumber(order.StartedTimeTicks)
	end)
	started = startedOk and started or nil
	local found = false
	local ok = pcall(function()
		local history = quest.TodayQuestHistoryData
		if history == nil then
			return
		end
		for _, row in pairs(history) do
			local elements = row.HistoryElementMap or row.historyElementMap
			if elements ~= nil then
				for missionId, element in pairs(elements) do
					local name = tostring(missionId):lower()
					if element ~= nil and name:find(prefix, 1, true) == 1 then
						local tick = tonumber(element.EndTick or element.endTick) or 0
						local thisOrder = started == nil or started < 0 or tick >= started
						if name:sub(-3) == "_go" then
							if thisOrder and (element.IsSuccess or element.isSuccess) then
								found = true
							end
						elseif element.IsActive or element.isActive then
							found = true
						end
					end
				end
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

-- The exact selection sets that have a Broken state offering the repair interaction this mod
-- counts (see REPAIR_TAGS in build_data.py). Catalogue variants share these: all 8 kitchen
-- ranges use KitchenRange01, every TV and wall TV uses TV01, the three LG OLED TVs use
-- LGOLEDFlex, and so on. Tested in game by breaking every variant (2026-12-04).
-- Matching by name also caught objects that cannot break, such as FootBathBasket01,
-- WineFridge01, Toilet04 and the D_Sink01 counter units, which left the job impossible.
-- PCCafeComputer is left out because its repair is Object_PC_Repair, which is not counted.
-- There is no runtime check for this: StateComponent:HasState("Broken", "Broken") returned
-- false even for objects that break.
local FIXTURE_SETS = {
	-- "My sink will not stop dripping": a kitchen sink bowl or a bathroom washstand.
	SinkBowl01 = { SinkBowl01 = true, Washstand01 = true },
	Bath = { Bath01 = true },
	Toilet01 = { Toilet01 = true },
	Fridge = { Fridge01 = true, Fridge02 = true, Fridge04 = true },
	TV = { TV01 = true, LGOLEDFlex = true },
	Computer = { Computer01 = true },
	Range = { KitchenRange01 = true, Induction01 = true },
}

local function selectionMatches(selection, wanted)
	local sets = FIXTURE_SETS[wanted]
	if sets ~= nil then
		return sets[selection] == true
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

-- Breaks every fixture the job needs once the worker has arrived, and remembers which objects it
-- broke. The game counts each repair itself, the moment the repair animation ends (mission
-- condition InteractionCount on the repair interaction, see REPAIR_INTERACTIONS in
-- build_data.py), so the celebration a repair-loving Zoi plays afterwards cannot lose it. A
-- two-fixture job has one step with a condition per fixture, so they can be fixed in any order.
local function prepareRepair(order, character, siteId)
	local needed = REPAIRS[tostring(order.TemplateId)]
	if needed == nil then
		return
	end
	local current = currentMission(order)
	if current ~= "" and current:match("_Step%d+$") == nil then
		-- Still on the "go to the client" step.
		return
	end
	local key = tostring(idValue(order.OrderInstanceId) or order.TemplateId) .. ":repair"
	if preparedOrders[key] then
		return
	end
	local remaining = {}
	for _, name in ipairs(needed) do
		remaining[name] = true
	end
	job.brokenIds = job.brokenIds or {}
	-- Every matching fixture on the lot, so the broken one can be picked at random. Taking the
	-- first match always chose the same one, because a lot's objects load in the same order.
	local candidates = {}
	forEachSiteObject(siteId, function(object, objectId)
		local selection = tostring(object:GetObjectSelectionSetId() or "")
		for name in pairs(remaining) do
			if selectionMatches(selection, name) and component(object, "State", 12) ~= nil then
				candidates[name] = candidates[name] or { broken = {}, working = {} }
				local entry = { object = object, id = objectId, selection = selection }
				local group = objectIsBroken(object) == true and "broken" or "working"
				table.insert(candidates[name][group], entry)
				return
			end
		end
	end)
	for name, found in pairs(candidates) do
		-- A loaded game keeps the break, so a fixture that is already broken is the one to repair.
		-- Breaking another would also replay the spark effect.
		local pick = found.broken[1]
		local note = "already broken"
		if pick == nil and #found.working > 0 then
			local index = math.random(#found.working)
			pick = found.working[index]
			note = "picked " .. tostring(index) .. " of " .. tostring(#found.working)
			pcall(function()
				component(pick.object, "State", 12):ChangeState("Broken", "Broken", character:GetEntityId())
			end)
		end
		if pick ~= nil and objectIsBroken(pick.object) == true then
			remaining[name] = nil
			-- A plain number: the id from the lot's object list must not be kept past this update.
			job.brokenIds[#job.brokenIds + 1] = idValue(pick.id)
			print("[BlueCollar] " .. pick.selection .. " is broken for the job (" .. note .. ")")
		end
	end
	if next(remaining) == nil then
		preparedOrders[key] = true
	end
end

local function inState(object, stateId)
	local state = component(object, "State", 12)
	if state == nil then
		return false
	end
	local ok, inside = pcall(function()
		return state:IsInState(stateId, stateId)
	end)
	return ok and inside == true
end

-- Calls visit(object) for each object this job broke, found again on the lot by number.
local function forEachBrokenFixture(siteId, brokenIds, visit)
	if siteId == nil or brokenIds == nil or #brokenIds == 0 then
		return
	end
	local wanted = {}
	for _, number in ipairs(brokenIds) do
		wanted[number] = true
	end
	forEachSiteObject(siteId, function(object, objectId)
		if wanted[idValue(objectId)] then
			visit(object)
		end
	end)
end

-- A failed TV, PC or fridge repair (Housework below 8) turns the appliance to Garbage.
-- Checked once a second: it walks the lot's objects.
local function ruinedFixture(seconds)
	if job == nil or job.brokenIds == nil or #job.brokenIds == 0 then
		return false
	end
	job.ruinTimer = (job.ruinTimer or 0) - (seconds or 0)
	if job.ruinTimer > 0 then
		return false
	end
	job.ruinTimer = 1
	local ruined = false
	forEachBrokenFixture(job.site, job.brokenIds, function(object)
		if inState(object, "Garbage") then
			ruined = true
		end
	end)
	return ruined
end

-- The vanilla repair sometimes leaves a fixture showing as broken although the job counted it.
-- After a successful job, anything this job broke is put right.
local function restoreFixtures(siteId, brokenIds, character)
	forEachBrokenFixture(siteId, brokenIds, function(object)
		if objectIsBroken(object) == true and not inState(object, "Garbage") then
			component(object, "State", 12):ChangeState("Normal", "Normal", character:GetEntityId())
			print("[BlueCollar] A repaired fixture was still broken, so it was put right")
		end
	end)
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
			return problem or "inside"
		end
		-- Same note as a refresh, so the place log only prints when something changes.
		return "inside"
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

local function ownHomeJob(character, siteId)
	local home = playerHome(character)
	if home == nil then
		return false
	end
	return samePlace(home, siteId)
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

local REVIEW_BUFF_PREFIX = "BC_Buff_CleanReview_"

-- Posts a buff's activity notice. Adding a buff that is already active does not post the notice
-- again, so an active one is taken off first.
local function postNotice(character, buffId)
	if hasBuff(character, buffId) then
		removeBuffNow(character, buffId)
	end
	addBuffNow(character, buffId)
end

-- Every finished clean gets its own review two hours later, even when jobs overlap. This queue
-- delivers the verdict. The review buff is only the "cleaning finished" notice: its own finish
-- script never delivered anything in testing (2026-12-04). It does survive a save though, so after
-- a reload an active review buff is turned back into a queued review (see restoreReviews).
local function giveCleanReview(character, template)
	local needed = CLEAN_REVIEW[template]
	if needed == nil then
		return false
	end
	local reviewBuff = REVIEW_BUFF_PREFIX .. tostring(needed)
	postNotice(character, reviewBuff)
	local now = gameMinute()
	local review = { level = needed, worker = character:GetEntityId(), buff = reviewBuff }
	if now ~= nil then
		review.at = now + 120
	else
		-- No clock: deliver when the two-hour review buff runs out instead.
		review.whenBuffEnds = true
	end
	reviewQueue[#reviewQueue + 1] = review
	print("[BlueCollar] Cleaning review scheduled in 2 hours. Housework line is " .. tostring(needed) .. ". Queue has " .. tostring(#reviewQueue))
	return true
end

-- Lua state does not survive loading a save, but the review buffs do. Each one still running
-- becomes a review delivered when it runs out. Overlapping reviews of the same level share one
-- buff, so only the newest of those can be restored.
local function restoreReviews(character)
	for level = 3, 6 do
		local reviewBuff = REVIEW_BUFF_PREFIX .. tostring(level)
		if hasBuff(character, reviewBuff) then
			reviewQueue[#reviewQueue + 1] = { level = level, worker = character:GetEntityId(), buff = reviewBuff, whenBuffEnds = true }
			print("[BlueCollar] Restored a pending cleaning review from the save. Housework line is " .. tostring(level))
		end
	end
end

local function deliverReview(character, review)
	local worker = findCharacter(review.worker) or character
	if worker == nil then
		return false
	end
	local level = houseworkLevel(worker)
	print("[BlueCollar] Cleaning review delivered. Housework=" .. tostring(level) .. " needs=" .. tostring(review.level))
	if level ~= nil and level < review.level then
		postNotice(worker, "BC_Buff_CleanUnhappy")
		addCurrency(worker, "Mew", -100)
	else
		postNotice(worker, "BC_Buff_CleanPleased")
	end
	return true
end

local function reviewDue(character, review, now)
	if review.whenBuffEnds then
		local worker = findCharacter(review.worker) or character
		return worker ~= nil and not hasBuff(worker, review.buff)
	end
	return now ~= nil and now >= review.at
end

local function settleReview(character)
	if #reviewQueue == 0 then
		return
	end
	local now = gameMinute()
	local waiting = {}
	for _, review in ipairs(reviewQueue) do
		if not reviewDue(character, review, now) or not deliverReview(character, review) then
			waiting[#waiting + 1] = review
		end
	end
	reviewQueue = waiting
end

local function careerComponent(character)
	local career = component(character, "Career", 60)
	local nativeOk, native = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, inzoi.EB2ComponentType.Career)
	end)
	if nativeOk and native ~= nil then
		career = native
	end
	return career
end

-- Freelance totals as plain numbers, so a snapshot taken at the start of a job stays fixed.
local function freelanceStats(character)
	local career = careerComponent(character)
	if career == nil then
		return nil
	end
	local ok, stats = pcall(function()
		return career:GetStatistics()
	end)
	if not ok or stats == nil then
		return nil
	end
	return {
		completed = tonumber(stats.TotalCompletedOrders) or 0,
		failed = tonumber(stats.TotalFailedOrders) or 0,
		rating = tonumber(stats.AverageRating) or 0,
	}
end

local function writeStat(character, field, value)
	local career = careerComponent(character)
	if career == nil then
		return
	end
	pcall(function()
		career:GetStatistics()[field] = value
	end)
	pcall(function()
		career.Statistics[field] = value
	end)
end

-- The game averages every finished order into the rating, completed and failed alike, using
-- its own client satisfaction. Blue Collar replaces that per job:
--   completed: the order counts once, as a perfect rating.
--   called off (wrong address, prank, changed mind): not the player's fault, so the rating and
--     the failed total go back to what they were before the job.
--   failed any other way (ran out of time): left as the game scored it.
local function settleRating(character, before, calledOff)
	if before == nil then
		print("[BlueCollar] Freelance statistics were not readable when the job started")
		return
	end
	local after = freelanceStats(character)
	if after == nil then
		print("[BlueCollar] Freelance statistics were not readable")
		return
	end
	if calledOff then
		if after.failed > before.failed then
			writeStat(character, "TotalFailedOrders", before.failed)
		end
		if after.rating ~= before.rating then
			writeStat(character, "AverageRating", before.rating)
		end
		print(string.format("[BlueCollar] Called-off job left out of the rating (%.2f kept)", before.rating))
		return
	end
	if after.completed <= before.completed then
		return
	end
	local previous = before.completed + before.failed
	local updated = math.min(1, (before.rating * previous + 1) / (previous + 1))
	writeStat(character, "AverageRating", updated)
	print(string.format("[BlueCollar] Rating %.2f -> %.2f across %d orders", after.rating, updated, previous + 1))
	return true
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

-- After a job ends the pass stays while the worker is still on that lot, so they can walk out.
-- It is refreshed every couple of seconds rather than every tick, and taken from the Zoi
-- who held it even if the player has switched to someone else.
local function updateHeldDoor(seconds)
	if heldDoor == nil then
		return
	end
	local holder = findCharacter(heldDoor.worker)
	if holder ~= nil and standingAt(holder, heldDoor.site) then
		heldDoor.timer = (heldDoor.timer or 0) - seconds
		if heldDoor.timer <= 0 then
			setDoorPrivilege(holder, true, heldDoor.site)
			heldDoor.timer = 2
		end
		return
	end
	if holder ~= nil then
		revokeDoorPass(holder)
	end
	heldDoor = nil
end

-- Job listings. Every Blue Collar template used to be open 8:00-17:00, so all of them were listed
-- all day. Each game day now gives every job a random window, or none, and the client sets the
-- templates' hours to match. The game's hourly freelance refresh re-reads those hours, so it lists
-- a job when its window opens and removes it when it closes.
local SCHEDULED_ORDERS = {
	"BC_Order_PlumbingSink", "BC_Order_PlumbingBath", "BC_Order_PlumbingToilet", "BC_Order_PlumbingBoth",
	"BC_Order_CleanerQuick", "BC_Order_CleanerStandard", "BC_Order_CleanerDeep", "BC_Order_CleanerFull",
	"BC_Order_ElectricalFridge", "BC_Order_ElectricalPC", "BC_Order_ElectricalTelevision",
	"BC_Order_ElectricalRange", "BC_Order_ElectricalBoth",
}
local LISTING_OFF_PERCENT = 25     -- chance a job is not listed at all that day
local LISTING_FIRST_HOUR = 8       -- earliest opening hour
local LISTING_LAST_START = 15      -- latest opening hour
local LISTING_MIN_HOURS = 3
local LISTING_MAX_HOURS = 6
local LISTING_CLOSE_HOUR = 18      -- nothing stays listed past this hour
local LISTING_CLOSED_START = 0     -- the hours of a job that is not listed today
local LISTING_CLOSED_END = 0
local SCHEDULE_RESEND_SECONDS = 5  -- the client ignores repeats, so a resend is only a message
local scheduleDay = nil
local scheduleText = nil
local scheduleTimer = 0

-- The same day always gives the same listings, so reloading a save does not reshuffle them.
-- A small generator of its own keeps this apart from math.random.
local function daySchedule(day)
	local state = (day * 7919 + 104729) % 2147483647
	local function roll(count)
		state = (state * 48271) % 2147483647
		return state % count
	end
	local parts = {}
	local listed = 0
	for _, orderId in ipairs(SCHEDULED_ORDERS) do
		local startHour, endHour = LISTING_CLOSED_START, LISTING_CLOSED_END
		if roll(100) >= LISTING_OFF_PERCENT then
			startHour = LISTING_FIRST_HOUR + roll(LISTING_LAST_START - LISTING_FIRST_HOUR + 1)
			local length = LISTING_MIN_HOURS + roll(LISTING_MAX_HOURS - LISTING_MIN_HOURS + 1)
			endHour = math.min(startHour + length, LISTING_CLOSE_HOUR)
			listed = listed + 1
		end
		parts[#parts + 1] = orderId .. ":" .. tostring(startHour) .. ":" .. tostring(endHour)
	end
	return table.concat(parts, ";"), listed
end

local function updateSchedule(character, seconds)
	scheduleTimer = scheduleTimer - seconds
	if scheduleTimer > 0 then
		return
	end
	scheduleTimer = SCHEDULE_RESEND_SECONDS
	local time = manager("FB2TimeManager")
	if time == nil then
		return
	end
	local ok, day = pcall(function()
		return tonumber(time:GetDay())
	end)
	if not ok or day == nil then
		return
	end
	if day ~= scheduleDay then
		local listed
		scheduleText, listed = daySchedule(day)
		scheduleDay = day
		print("[BlueCollar] Listings for day " .. tostring(day) .. ": " .. tostring(listed) .. " of " .. tostring(#SCHEDULED_ORDERS) .. " jobs open today. " .. scheduleText)
	end
	sendToClient(character, "bc_schedule", scheduleText)
end

local startupChecked = false

-- Runs once after a game loads. Pending cleaning reviews come back from their buffs, and a game
-- saved during a job can come back with the vanilla door bypass buff (a full day long) and
-- nothing left in this script to take it away.
local function startupChecks(character, order)
	if startupChecked then
		return
	end
	startupChecked = true
	restoreReviews(character)
	if order == nil and hasBuff(character, "Ignore_Door_Permission") then
		print("[BlueCollar] Removing a door pass left over from a saved job")
		revokeDoorPass(character)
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
	updateSchedule(character, seconds)
	local order = activeOrder(character)
	startupChecks(character, order)
	if order == nil then
		updateHeldDoor(seconds)
		noteCleanSignal(character)
		if cleanVisit ~= nil then
			if cleanVisit.finished and not cleanVisit.calledOff then
				giveCleanReview(character, cleanVisit.template)
				cleanVisit = nil
			else
				cleanVisit.left = cleanVisit.left - seconds
				if cleanVisit.left <= 0 or cleanVisit.calledOff then
					cleanVisit = nil
				end
			end
		end
		if job ~= nil then
			local worker = findCharacter(job.worker) or character
			if settleRating(worker, job.statsBefore, job.calledOff) then
				restoreFixtures(job.site, job.brokenIds, worker)
			end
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
			statsBefore = freelanceStats(character),
		}
		local clientSpawn = order.ClientInfo and order.ClientInfo.SpawnSiteEntityId
		print("[BlueCollar] Job " .. tostring(order.TemplateId) .. " using=" .. describe(siteId) .. " listed=" .. describe(clientSpawn) .. " home=" .. describe(playerHome(character)))
		if ownHomeJob(character, siteId) then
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
	if job.ruined then
		-- The order was failed when the appliance was ruined. The game closes it on its next update.
		return
	end
	markSite(character, siteId, seconds)
	-- One job house: the lot on the listing. Nothing else is checked, broken or unlocked.
	local onSite = standingAt(character, siteId)
	local activeSite = siteId
	local indoorOk, indoor = pcall(function()
		return character:IsIndoor()
	end)
	local stillInside = indoorOk and indoor == true
	local arrived = goCompleted(character, order)
	local doorSite = siteId
	if (onSite or arrived) and validId(doorSite) then
		job.doorTimer = (job.doorTimer or 0) - seconds
		if not job.doorGranted or job.doorTimer <= 0 then
			if setDoorPrivilege(character, true, doorSite) then
				job.doorGranted = true
				job.doorTimer = 2
				heldDoor = { site = doorSite, worker = job.worker, timer = 0 }
			end
		end
	elseif (job.doorGranted or heldDoor ~= nil) and not stillInside then
		local holder = heldDoor and findCharacter(heldDoor.worker) or nil
		revokeDoorPass(holder or character)
		job.doorGranted = false
		heldDoor = nil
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
		elseif not requirementsMet(order, activeSite) then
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
			job.checked = true
		end
		if job.calledOff then
			return
		end
	end
	-- Only once the house has passed the checks above, so a job that is called off does not
	-- leave the client with a fixture that was broken for nothing.
	if onSite and job.checked then
		if tostring(order.TemplateId):sub(1, 16) == "BC_Order_Cleaner" and stillInside then
			prepareCleanHouse(order, character, activeSite)
		end
		prepareRepair(order, character, activeSite)
	end
	-- A botched repair ruined the client's appliance: the job fails on the spot, as if it had run
	-- out of time, and the client charges a fee like an unhappy cleaning review.
	if ruinedFixture(seconds) then
		job.ruined = true
		postNotice(character, "BC_Buff_RepairRuined")
		addCurrency(character, "Mew", -100)
		local freelance = manager("FB2FreelanceManager")
		local failed = freelance ~= nil and pcall(function()
			freelance:OnOrderExpired(order.OrderInstanceId)
		end)
		print("[BlueCollar] The repair ruined the appliance. Job failed: " .. tostring(failed))
		return
	end
	-- Only the job house. Being indoors somewhere else, including at home, is not this site.
	local atClient = arrived and indoorsAt(character, siteId)
	noteCleanSignal(character)
	job.buffTimer = job.buffTimer - seconds
	logPlace(character, siteId, atClient, setAtClient(character, atClient))
end

-- The job only needs checking a few times a second. Each check walks lot objects and quest
-- history, so running it every simulation tick is wasted work.
local UPDATE_SECONDS = 0.2
local pendingSeconds = 0

-- Everything here belongs to one loaded game. Loading another save must not carry it over,
-- or entity ids from the old game would be used against Zois in the new one.
local function resetState()
	job = nil
	heldDoor = nil
	doorMode = nil
	trackedSite = nil
	markerTimer = 0
	cleanVisit = nil
	preparedOrders = {}
	reviewQueue = {}
	startupChecked = false
	pendingSeconds = 0
	scheduleDay = nil
	scheduleText = nil
	scheduleTimer = 0
end

---@param self table
---@param owner FB2TimeManager
function M.on_begin(self, owner)
	resetState()
	-- Varies which fixture breaks between sessions as well as between jobs.
	math.randomseed(os.time())
	print("[BlueCollar] Job controller ready")
end

---@param self table
---@param owner FB2TimeManager
---@param dt number
function M.on_tick(self, owner, dt)
	local seconds = tonumber(dt) or 0
	-- Without a usable dt (zero or missing), fall back to updating on every tick.
	if seconds > 0 then
		pendingSeconds = pendingSeconds + seconds
		if pendingSeconds < UPDATE_SECONDS then
			return
		end
		seconds = pendingSeconds
		pendingSeconds = 0
	end
	local ok, problem = pcall(updateJob, seconds)
	if not ok then
		print("[BlueCollar] Job update failed: " .. tostring(problem))
	end
end

---@param self table
---@param owner FB2TimeManager
function M.on_end(self, owner)
	pcall(endJob)
	resetState()
end

return M
