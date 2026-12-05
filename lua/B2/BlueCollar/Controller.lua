-- Blue Collar job controller (simulation thread).
--
-- Runs the active Blue Collar freelance job for the possessed Zoi:
--   * checks the listed house when the worker arrives (wrong address, prank, client changed mind)
--   * breaks the fixtures a repair job needs, or dirties the house for a cleaning job
--   * lets the worker through the client's doors, and marks the house on the minimap and world map
--   * flags the worker while inside the house so the job's actions become available
--   * fails a repair on the spot when it ruins the appliance
--   * delivers cleaning reviews and keeps the freelance rating fair
-- It also gives the job listings random daily hours. Client commands (map marker, listing hours)
-- are run by B1/BlueCollar/Client.lua. Repairs themselves are counted by the game: see
-- REPAIR_INTERACTIONS in build_data.py.

local M = {}

-------------------------------------------------------------------------------
-- Settings
-------------------------------------------------------------------------------

local AT_CLIENT_BUFF = "BC_Buff_AtClientHome"
local AT_CLIENT_REFRESH_SECONDS = 10   -- the flag buff lasts 30 game minutes; keep it topped up
local DOOR_REFRESH_SECONDS = 2
local MARKER_REFRESH_SECONDS = 3       -- the world map's freelance marker slot can be taken back
local UPDATE_SECONDS = 0.2             -- each update walks lot objects and quest history
local REVIEW_DELAY_MINUTES = 120
local REVIEW_FEE = -100
local RUINED_FEE = -100
local CURRENCY = "Mew"
-- The game's "first freelance job" milestone, also given for a first delivery or creative job.
local FIRST_JOB_MILESTONE = "Milestone_Career_FirstFreelanceComplete"

-- Housework level the client expects, per cleaning job.
local CLEAN_REVIEW = {
	BC_Order_CleanerQuick = 3,
	BC_Order_CleanerStandard = 4,
	BC_Order_CleanerDeep = 5,
	BC_Order_CleanerFull = 6,
}
local REVIEW_BUFF_PREFIX = "BC_Buff_CleanReview_"
local CLEAN_SIGNAL_BUFF = "BC_Buff_CleanStepDone"
local CLEAN_SIGNAL_WAIT_SECONDS = 30 -- how long after a cleaning job ends its signal is awaited

-- Fixtures each repair job breaks, in the order of the job's text.
local REPAIRS = {
	BC_Order_PlumbingSink = { "Sink" },
	BC_Order_PlumbingBath = { "Bath" },
	BC_Order_PlumbingToilet = { "Toilet" },
	BC_Order_PlumbingBoth = { "Sink", "Toilet" },
	BC_Order_ElectricalFridge = { "Fridge" },
	BC_Order_ElectricalPC = { "Computer" },
	BC_Order_ElectricalTelevision = { "TV" },
	BC_Order_ElectricalRange = { "Range" },
	BC_Order_ElectricalBoth = { "TV", "Fridge" },
}

-- The interaction tag each repair step counts (REPAIR_INTERACTIONS in build_data.py).
local REPAIR_TAGS = {
	Sink = "BC_Repair_Sink",
	Bath = "BC_Repair_Bath",
	Toilet = "BC_Repair_Toilet",
	Fridge = "BC_Repair_Fridge",
	Computer = "BC_Repair_PC",
	TV = "BC_Repair_Television",
	Range = "BC_Repair_Range",
}

-- The exact selection sets that have a Broken state offering the repair interaction the job
-- counts. Catalogue variants share them: all 8 kitchen ranges use KitchenRange01, every TV and
-- wall TV uses TV01, the three LG OLED TVs use LGOLEDFlex, and so on. Tested in game by breaking
-- every variant (2026-12-04). Matching by name also caught objects that cannot break, such as
-- FootBathBasket01, WineFridge01, Toilet04 and the D_Sink01 counter units, which left the job
-- impossible. PCCafeComputer is left out because its repair is Object_PC_Repair, which is not
-- counted. There is no runtime check for this: StateComponent:HasState("Broken", "Broken")
-- returned false even for objects that break.
local FIXTURE_SETS = {
	-- "My sink will not stop dripping": a kitchen sink bowl or a bathroom washstand.
	Sink = { SinkBowl01 = true, Washstand01 = true },
	Bath = { Bath01 = true },
	Toilet = { Toilet01 = true },
	Fridge = { Fridge01 = true, Fridge02 = true, Fridge04 = true },
	TV = { TV01 = true, LGOLEDFlex = true },
	Computer = { Computer01 = true },
	Range = { KitchenRange01 = true, Induction01 = true },
}

-- Selection set names are compared in lower case. They are FNames, which ignore case and keep
-- whichever spelling the game created first, so the same TV can report "TV01" in one session
-- and "Tv01" in another (seen 2026-12-05; a case-sensitive match called the job off).
for name, set in pairs(FIXTURE_SETS) do
	local lower = {}
	for selection in pairs(set) do
		lower[selection:lower()] = true
	end
	FIXTURE_SETS[name] = lower
end

-- Job listings. Each game day every job gets a random window, or none, and the client sets the
-- templates' hours to match. The game's hourly freelance refresh re-reads those hours (tested
-- 2026-12-05), so it lists a job when its window opens and removes it when it closes.
local SCHEDULED_ORDERS = {
	"BC_Order_PlumbingSink", "BC_Order_PlumbingBath", "BC_Order_PlumbingToilet", "BC_Order_PlumbingBoth",
	"BC_Order_CleanerQuick", "BC_Order_CleanerStandard", "BC_Order_CleanerDeep", "BC_Order_CleanerFull",
	"BC_Order_ElectricalFridge", "BC_Order_ElectricalPC", "BC_Order_ElectricalTelevision",
	"BC_Order_ElectricalRange", "BC_Order_ElectricalBoth",
}
local LISTING_OFF_PERCENT = 25     -- chance a job is not listed at all that day
local LISTING_FIRST_HOUR = 8       -- earliest opening hour
local LISTING_LAST_START = 14      -- latest opening hour (still open 3 hours before closing)
local LISTING_MIN_HOURS = 3
local LISTING_MAX_HOURS = 6
local LISTING_CLOSE_HOUR = 17      -- 5 pm, the app's "8 to 5" for Blue Collar jobs
local LISTING_CLOSED_START = 0     -- 0:0 = not listed (tested 2026-12-05)
local LISTING_CLOSED_END = 0
local SCHEDULE_RESEND_SECONDS = 5  -- the client ignores repeats, so a resend is only a message

-------------------------------------------------------------------------------
-- State. Everything here belongs to one loaded game; resetState clears it.
--
-- Entity ids handed to Lua are often references into native memory: an order's fields, or a lot's
-- object list (GetObjects returns a reference to the array). Kept past the current update they can
-- point at freed memory once the order ends or the list changes, and the game crashes reading
-- them. So job sites are kept as the site's own id, which lives as long as the site (the whole
-- game), and objects are kept as plain numbers and looked up again when needed.
-------------------------------------------------------------------------------

local job = nil              -- the active job, see startJob
local heldDoor = nil         -- door pass kept after a job so the worker can walk out: { site, worker, timer }
local doorMode = nil         -- "guest" or "legacy", see grantDoorPass
local markedSite = nil       -- the job house marked on the maps
local markerTimer = 0
local cleanVisit = nil       -- the latest cleaning job, until its final-task signal is read
local preparedOrders = {}    -- order keys whose house has been prepared (repairs: the fixtures broken)
local reviewQueue = {}       -- cleaning reviews waiting to be delivered
local reviewsRestored = {}   -- Zois (entity number) whose saved reviews were restored, see restoreReviews
local reported = {}          -- one-time log lines already printed
local lastPlaceLog = ""
local startupChecked = false
local pendingSeconds = 0
local scheduleDay = nil
local scheduleText = nil
local scheduleTimer = 0

-------------------------------------------------------------------------------
-- General helpers
-------------------------------------------------------------------------------

local function report(key, message)
	if reported[key] then
		return
	end
	reported[key] = true
	print("[BlueCollar] " .. message)
end

-- Runs a CLI command. Returns its data string (or "") on success, nil and a message on failure.
local function runCli(command)
	local ok, success, message, data = pcall(inzoi.cli.execute, command)
	if not ok or not success then
		return nil, ok and tostring(message) or tostring(success)
	end
	return type(data) == "string" and data or "", nil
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
	return id ~= nil and tostring(id) or tostring(value)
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
	return ok and result or nil
end

local function findCharacter(id)
	local entities = manager("FB2EntityManager")
	if entities == nil or id == nil then
		return nil
	end
	local ok, character = pcall(function()
		return entities:FindCharacter(id)
	end)
	return ok and character or nil
end

local function findSite(siteId)
	local entities = manager("FB2EntityManager")
	if entities == nil or not validId(siteId) then
		return nil
	end
	local ok, site = pcall(function()
		return entities:FindSite(siteId)
	end)
	return ok and site or nil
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
	if controller == nil then
		return nil
	end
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
	return cachedOk and cached or nil
end

local COMPONENT_INDEX = { State = 12, Skill = 34, Dusty = 38, Mission = 45, Quest = 53, Career = 60, Memory = 62 }

local function componentType(name)
	local types = inzoi.EB2ComponentType
	return types and types[name] or COMPONENT_INDEX[name]
end

-- A game object's component. object:GetComponent is the form proven on objects.
local function objectComponent(object, name)
	if object == nil then
		return nil
	end
	local ok, value = pcall(function()
		return object:GetComponent(componentType(name))
	end)
	return ok and value or nil
end

-- A Zoi's component. FB2Entity.GetComponent is the form proven on characters.
local function characterComponent(character, name)
	if character == nil then
		return nil
	end
	local ok, value = pcall(function()
		return inzoi.FB2Entity.GetComponent(character, componentType(name))
	end)
	if ok and value ~= nil then
		return value
	end
	ok, value = pcall(function()
		return character:GetComponent(componentType(name))
	end)
	return ok and value or nil
end

local function inState(object, stateId)
	local state = objectComponent(object, "State")
	if state == nil then
		return false
	end
	local ok, inside = pcall(function()
		return state:IsInState(stateId, stateId)
	end)
	return ok and inside == true
end

local function changeState(object, stateId, instigator)
	local state = objectComponent(object, "State")
	if state == nil then
		return
	end
	pcall(function()
		state:ChangeState(stateId, stateId, instigator:GetEntityId())
	end)
end

-- Calls visit(object, objectId) for every object on a lot. objectId is only valid during the call.
-- Returns the site.
local function forEachSiteObject(siteId, visit)
	local entities = manager("FB2EntityManager")
	local site = findSite(siteId)
	if entities == nil or site == nil then
		return nil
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

-- The site's own id, which is safe to keep (see State above).
local function stableSiteId(siteId)
	local site = findSite(siteId)
	if site == nil then
		return nil
	end
	local ok, stable = pcall(function()
		return site:GetEntityId()
	end)
	return ok and validId(stable) and stable or nil
end

-- The site's data id, e.g. "RedCity_Residence_Up6_Free".
local function siteDataId(siteId)
	local site = findSite(siteId)
	if site == nil then
		return nil
	end
	local ok, dataId = pcall(function()
		return site:GetSiteId()
	end)
	return ok and dataId ~= nil and tostring(dataId) or nil
end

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

-------------------------------------------------------------------------------
-- Buffs, money and script commands
-------------------------------------------------------------------------------

local function hasBuff(character, buffId)
	local buffs = characterComponent(character, "Buff")
	if buffs == nil then
		return false
	end
	local ok, has = pcall(function()
		return buffs:HasBuff(buffId)
	end)
	return ok and has == true
end

-- Adds a buff, falling back to the CLI. Returns nil, or a problem message for the log.
local function addBuff(character, buffId)
	local buffs = characterComponent(character, "Buff")
	if buffs ~= nil then
		local added = pcall(function()
			buffs:AddBuff(buffId, nil, "None")
		end)
		if added then
			return nil
		end
	end
	local _, problem = runCli("buff.add entity_id=" .. describe(character:GetEntityId()) .. " buff_id=" .. buffId)
	return problem
end

-- Removes a buff both ways: a removal that misses does no harm.
local function removeBuff(character, buffId)
	local buffs = characterComponent(character, "Buff")
	if buffs ~= nil then
		pcall(function()
			buffs:RemoveBuff(buffId)
		end)
	end
	runCli("buff.remove entity_id=" .. describe(character:GetEntityId()) .. " buff_id=" .. buffId)
end

-- Posts a buff's activity notice. Adding a buff that is already active does not post the notice
-- again, so an active one is taken off first.
local function postNotice(character, buffId)
	if hasBuff(character, buffId) then
		removeBuff(character, buffId)
	end
	addBuff(character, buffId)
end

-- Runs one data-script command on the Zoi, the way a Script table row would.
-- Returns true, or false and the error.
local function executeOnSelf(character, command, fill, run)
	local selfId = character:GetEntityId()
	local contextOk, context = pcall(function()
		return inzoi.FB2ScriptContext(selfId, selfId, inzoi.EB1ScriptReason.Job)
	end)
	local executeOk, execute = pcall(function()
		return inzoi.FB1Execute()
	end)
	if not contextOk or not executeOk or context == nil or execute == nil then
		return false, "script context could not be made"
	end
	execute.BaseObject = inzoi.EB1BaseObject.Self
	execute.Command = inzoi.EB1ExecuteType[command]
	execute.Prob = 1
	fill(execute)
	return pcall(run, context, execute)
end

local function addCurrency(character, amount)
	executeOnSelf(character, "AddCurrency", function(execute)
		execute.S1 = CURRENCY
		execute.F1 = amount
	end, function(context, execute)
		inzoi.FB2Script_Currency.Execute_AddCurrency(context, execute)
	end)
end

local function setDoorPrivilegeScript(character, allowed)
	executeOnSelf(character, "SetDoorPrivilege", function(execute)
		execute.F1 = allowed and 1 or 0
	end, function(context, execute)
		inzoi.FB2Script_Character.Execute_SetDoorPrivilege(context, execute)
	end)
end

local function houseworkLevel(character)
	local skill = characterComponent(character, "Skill")
	if skill == nil then
		return nil
	end
	local ok, level = pcall(function()
		return skill:GetSkillLevel("Housework")
	end)
	return ok and tonumber(level) or nil
end

-------------------------------------------------------------------------------
-- Client messages and map markers
-------------------------------------------------------------------------------

local function sendToClient(character, messageType, content)
	if character == nil then
		return
	end
	pcall(function()
		inzoi.message.send_to_client(character:GetEntityId(), messageType, content or "")
	end)
end

local function clearMark(character)
	if markedSite ~= nil then
		local minimap = manager("FB2MinimapManager")
		if minimap ~= nil then
			pcall(function()
				minimap:RemoveTrackedEntity(markedSite)
			end)
		end
		sendToClient(character, "bc_marker_clear")
	end
	markedSite = nil
	markerTimer = 0
end

-- Tracks the house on the minimap and, through the client, swaps its world map pin for the
-- pulsing freelance-order icon. Resent every few seconds while the job runs.
local function markSite(character, siteId, seconds)
	if not sameId(siteId, markedSite) then
		clearMark(character)
		local minimap = manager("FB2MinimapManager")
		if minimap ~= nil then
			pcall(function()
				minimap:AddTrackedEntity(siteId, inzoi.EB1MinimapMarkColorType.FreelanceTarget)
			end)
		end
		markedSite = siteId
	end
	markerTimer = markerTimer - seconds
	if markerTimer > 0 then
		return
	end
	markerTimer = MARKER_REFRESH_SECONDS
	local name = siteDataId(siteId)
	if name ~= nil then
		sendToClient(character, "bc_marker", name)
	end
end

-------------------------------------------------------------------------------
-- Orders and places
-------------------------------------------------------------------------------

local function activeOrder(character)
	local freelance = manager("FB2FreelanceManager")
	if freelance == nil then
		return nil
	end
	local ok, order = pcall(function()
		return freelance:GetActiveOrderInstance(character:GetEntityId())
	end)
	if not ok or order == nil or tostring(order.TemplateId or ""):sub(1, 9) ~= "BC_Order_" then
		return nil
	end
	return order
end

local function isCleaningJob(template)
	return CLEAN_REVIEW[template] ~= nil
end

-- The job house. The listing's client is a random Zoi placed on a random home lot
-- (ClientInfo S2 = TPO_Site_Home), so SpawnSiteEntityId is the address on the listing and the
-- lot the "go to the client" step checks. The client's own home can be anywhere else, so it is
-- only a fallback for when no spawn lot was recorded. If the site cannot be looked up, the
-- order's own id is used for this update only.
local function clientSite(order)
	local client = order.ClientInfo
	if client == nil then
		return nil
	end
	local spawned = client.SpawnSiteEntityId
	if validId(spawned) then
		return stableSiteId(spawned) or spawned
	end
	local person = findCharacter(client.EntityId)
	if person ~= nil then
		local ok, home = pcall(function()
			return person:GetHomeSiteEntityId(false)
		end)
		if ok and validId(home) then
			return stableSiteId(home) or home
		end
	end
	return nil
end

-- The mission the order is on now, e.g. "BC_Mission_PlumbingSink_Step1". Empty when unreadable.
local function currentMission(order)
	local ok, value = pcall(function()
		return order.CurrentMissionDtId
	end)
	if ok and value ~= nil and tostring(value) ~= "None" then
		return tostring(value)
	end
	return ""
end

-- True once this order's "go to the client" step is done.
-- Only this order counts: today's quest history also holds earlier Blue Collar jobs.
local function goCompleted(character, order)
	local prefix = ("bc_mission_" .. tostring(order.TemplateId):sub(10) .. "_"):lower()
	local current = currentMission(order):lower()
	if current:find(prefix, 1, true) == 1 then
		return current:sub(-3) ~= "_go"
	end
	local quest = characterComponent(character, "Quest")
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
	return ok and validId(homeId) and homeId or nil
end

-- The listing is the worker's own home: a prank.
local function ownHomeJob(character, siteId)
	local home = playerHome(character)
	if home == nil then
		return false
	end
	if sameId(home, siteId) then
		return true
	end
	local homeName = siteDataId(home)
	return homeName ~= nil and homeName == siteDataId(siteId)
end

local function characterLocation(character)
	local ok, location = pcall(function()
		return character:GetLocation()
	end)
	return ok and location or nil
end

local function locatedAt(character, siteId)
	local ok, located = pcall(function()
		return character:GetLocatedSiteId()
	end)
	return ok and sameId(located, siteId)
end

-- On the lot, inside or out, including the door on the lot line.
local function standingAt(character, siteId)
	if not validId(siteId) then
		return false
	end
	if locatedAt(character, siteId) then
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

local function isIndoors(character)
	local ok, indoor = pcall(function()
		return character:IsIndoor()
	end)
	return ok and indoor == true
end

-- Indoors in this house. Being indoors somewhere else, including at home, is not this house.
local function indoorsAt(character, siteId)
	if not isIndoors(character) then
		return false
	end
	if locatedAt(character, siteId) then
		return true
	end
	local site = findSite(siteId)
	local location = characterLocation(character)
	if site == nil or location == nil then
		return false
	end
	local ok, inside = pcall(function()
		return site:IsIn(location)
	end)
	return ok and inside == true
end

-------------------------------------------------------------------------------
-- Doors. A guest pass works at occupied houses; unoccupied ones need the vanilla door bypass.
-------------------------------------------------------------------------------

-- The way in from the street. Usually the front door, but on a walled lot only the yard gates
-- count as outer (seen 2026-12-05 at RedCity_Residence_Up1_Empty, where every house door was inner).
local function outerDoor(siteId)
	local found = nil
	forEachSiteObject(siteId, function(object, objectId)
		if found ~= nil then
			return
		end
		local selection = tostring(object:GetObjectSelectionSetId() or ""):lower()
		local entrance = selection:find("door", 1, true) ~= nil or selection:find("gate", 1, true) ~= nil
		if not entrance or selection:find("bell", 1, true) ~= nil then
			return
		end
		local ok, outer = pcall(function()
			return object:CheckIsOuterGroundZone() == true
		end)
		if ok and outer then
			found = objectId
		end
	end)
	return found
end

local function doorAllows(character, doorId)
	local entities = manager("FB2EntityManager")
	if entities == nil or not validId(doorId) then
		return false
	end
	local ok, allowed = pcall(function()
		local door = entities:FindGameObject(doorId)
		return door ~= nil and door:CheckPermission(character:GetEntityId(), false) == true
	end)
	return ok and allowed == true
end

local function legacyDoorPass(character, grant)
	if grant then
		addBuff(character, "Ignore_Door_Permission")
	else
		removeBuff(character, "Ignore_Door_Permission")
	end
	setDoorPrivilegeScript(character, grant)
end

local function revokeDoorPass(character)
	pcall(function()
		character:RevokeKnockDoorVisitSitePrivilege()
	end)
	legacyDoorPass(character, false)
	doorMode = nil
end

-- Lets the worker through the house's doors. Returns false when the house has no outer door yet.
local function grantDoorPass(character, siteId)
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
			report("guest-on-" .. describe(siteId), "Guest pass granted at the outer door of " .. tostring(siteDataId(siteId)))
			return true
		end
		pcall(function()
			character:RevokeKnockDoorVisitSitePrivilege()
		end)
		report("door-legacy-" .. describe(siteId), "Guest pass was not accepted at " .. tostring(siteDataId(siteId)) .. ", so the door unlock is being used")
	end
	legacyDoorPass(character, true)
	doorMode = "legacy"
	return true
end

-- After a job ends the pass stays while the worker is still on that lot, so they can walk out.
-- It is refreshed every couple of seconds, and taken from the Zoi who held it even if the
-- player has switched to someone else.
local function updateHeldDoor(seconds)
	if heldDoor == nil then
		return
	end
	local holder = findCharacter(heldDoor.worker)
	if holder ~= nil and standingAt(holder, heldDoor.site) then
		heldDoor.timer = heldDoor.timer - seconds
		if heldDoor.timer <= 0 then
			grantDoorPass(holder, heldDoor.site)
			heldDoor.timer = DOOR_REFRESH_SECONDS
		end
		return
	end
	if holder ~= nil then
		revokeDoorPass(holder)
	end
	heldDoor = nil
end

-- During a job: the pass is on while the worker is at the house (or past the "go" step) and
-- comes off once they are outdoors away from it.
local function updateJobDoor(character, siteId, nearHouse, seconds)
	if nearHouse and validId(siteId) then
		job.doorTimer = (job.doorTimer or 0) - seconds
		if not job.doorGranted or job.doorTimer <= 0 then
			if grantDoorPass(character, siteId) then
				job.doorGranted = true
				job.doorTimer = DOOR_REFRESH_SECONDS
				heldDoor = { site = siteId, worker = job.worker, timer = 0 }
			end
		end
	elseif (job.doorGranted or heldDoor ~= nil) and not isIndoors(character) then
		local holder = heldDoor and findCharacter(heldDoor.worker) or nil
		revokeDoorPass(holder or character)
		job.doorGranted = false
		heldDoor = nil
	end
end

-------------------------------------------------------------------------------
-- The job house: checks, broken fixtures and dirt
-------------------------------------------------------------------------------

local function selectionOf(object)
	return tostring(object:GetObjectSelectionSetId() or ""):lower()
end

local function selectionMatches(selection, wanted)
	local sets = FIXTURE_SETS[wanted]
	if sets ~= nil then
		return sets[selection] == true
	end
	if wanted == "CleanTool" then
		-- Clean Surroundings plays a different animation for a vacuum, a broom, or a mop.
		return selection:find("vacuum", 1, true) ~= nil
			or selection:find("broom", 1, true) ~= nil
			or selection:find("mop", 1, true) ~= nil
	end
	return selection == wanted:lower()
end

-- A ruined (Garbage) appliance cannot be broken or repaired, so it does not count.
local function siteHas(siteId, wanted)
	local found = false
	forEachSiteObject(siteId, function(object)
		if not found and selectionMatches(selectionOf(object), wanted) and not inState(object, "Garbage") then
			found = true
		end
	end)
	return found
end

local function requirementsMet(template, siteId)
	if isCleaningJob(template) then
		return siteHas(siteId, "CleanTool")
	end
	for _, fixture in ipairs(REPAIRS[template] or {}) do
		if not siteHas(siteId, fixture) then
			return false
		end
	end
	return true
end

-- Breaks every fixture the job needs once the worker has arrived, and remembers which objects it
-- broke. The game counts each repair itself, the moment the repair animation ends (mission
-- condition InteractionCount on the repair interaction, see REPAIR_INTERACTIONS in
-- build_data.py), so the celebration a repair-loving Zoi plays afterwards cannot lose it. A
-- two-fixture job has one step with a condition per fixture, so they can be fixed in any order.
local function prepareRepair(order, character, siteId)
	local needed = REPAIRS[job.template]
	if needed == nil then
		return
	end
	local current = currentMission(order)
	if current ~= "" and current:lower():match("_step%d+$") == nil then
		return -- still on the "go to the client" step
	end
	local key = job.key .. ":repair"
	if preparedOrders[key] then
		-- Already broken for this order. Switching to another Zoi and back starts a new job record,
		-- so the fixtures it broke are kept with the order.
		job.brokenIds = job.brokenIds or preparedOrders[key]
		return
	end
	local remaining = {}
	for _, fixture in ipairs(needed) do
		remaining[fixture] = true
	end
	job.brokenIds = job.brokenIds or {}
	-- Every matching fixture on the lot, so the broken one is picked at random. Taking the first
	-- match always chose the same one, because a lot's objects load in the same order.
	local candidates = {}
	forEachSiteObject(siteId, function(object, objectId)
		local selection = selectionOf(object)
		for fixture in pairs(remaining) do
			if selectionMatches(selection, fixture) and objectComponent(object, "State") ~= nil and not inState(object, "Garbage") then
				candidates[fixture] = candidates[fixture] or { broken = {}, working = {} }
				local group = inState(object, "Broken") and "broken" or "working"
				table.insert(candidates[fixture][group], { object = object, id = idValue(objectId), selection = selection })
				return
			end
		end
	end)
	for fixture, found in pairs(candidates) do
		-- A loaded game keeps the break, so a fixture that is already broken is the one to repair.
		-- Breaking another would also replay the spark effect.
		local pick, note = found.broken[1], "already broken"
		if pick == nil and #found.working > 0 then
			local index = math.random(#found.working)
			pick, note = found.working[index], "picked " .. index .. " of " .. #found.working
			changeState(pick.object, "Broken", character)
		end
		if pick ~= nil and inState(pick.object, "Broken") then
			remaining[fixture] = nil
			job.brokenIds[#job.brokenIds + 1] = pick.id
			print("[BlueCollar] " .. pick.selection .. " is broken for the job (" .. note .. ")")
		end
	end
	if next(remaining) == nil then
		preparedOrders[key] = job.brokenIds
	end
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

-- The job's fixture a broken object stands for, e.g. "TV".
local function fixtureOf(object)
	local selection = selectionOf(object)
	for _, fixture in ipairs(REPAIRS[job.template] or {}) do
		if selectionMatches(selection, fixture) then
			return fixture
		end
	end
	return nil
end

-- The repair step counts the worker's own repair interaction. A fixture someone else put right
-- (another household Zoi, or a resident) is reported to the worker's missions the same way, so
-- the job still counts it. Reporting the worker's own repair a second time changes nothing.
local function creditRepair(object, fixture)
	local tag = REPAIR_TAGS[fixture]
	local worker = findCharacter(job.worker)
	local missions = characterComponent(worker, "Mission")
	if tag == nil or missions == nil then
		return false
	end
	local ok = pcall(function()
		missions:OnFinishInteractionTag(tag, object:GetEntityId())
	end)
	print("[BlueCollar] " .. fixture .. " repaired, counted for the job: " .. tostring(ok))
	return ok
end

-- Checks the fixtures this job broke, once a second (it walks the lot's objects). Returns true
-- when one was ruined: a failed TV, PC or fridge repair (Housework below 8) turns it to Garbage.
local function checkBrokenFixtures(seconds)
	if job.brokenIds == nil or #job.brokenIds == 0 then
		return false
	end
	job.fixtureTimer = (job.fixtureTimer or 0) - seconds
	if job.fixtureTimer > 0 then
		return false
	end
	job.fixtureTimer = 1
	job.credited = job.credited or {}
	local ruined = false
	forEachBrokenFixture(job.site, job.brokenIds, function(object)
		if inState(object, "Garbage") then
			ruined = true
			return
		end
		local number = idValue(object:GetEntityId())
		if number ~= nil and not job.credited[number] and not inState(object, "Broken") then
			local fixture = fixtureOf(object)
			if fixture ~= nil and creditRepair(object, fixture) then
				job.credited[number] = true
			end
		end
	end)
	return ruined
end

-- The vanilla repair sometimes leaves a fixture showing as broken although the job counted it.
-- After a successful job, anything the job broke is put right. A failed job leaves the client's
-- fixture broken.
local function restoreFixtures(finished, character)
	forEachBrokenFixture(finished.site, finished.brokenIds, function(object)
		if inState(object, "Broken") and not inState(object, "Garbage") then
			changeState(object, "Normal", character)
			print("[BlueCollar] A repaired fixture was still broken, so it was put right")
		end
	end)
end

-- Dirt for a cleaning job: a dusty shower, a knocked-over bin and dust spots.
local function prepareCleanHouse(character, siteId)
	local key = job.key .. ":clean"
	if preparedOrders[key] then
		return
	end
	local seen = 0
	local site = forEachSiteObject(siteId, function(object)
		seen = seen + 1
		local selection = selectionOf(object)
		if selection == "shower03" then
			local dusty = objectComponent(object, "Dusty")
			if dusty ~= nil then
				dusty:SetDustyValue(1, true)
			end
		elseif selection == "trashcan02" then
			changeState(object, "Broken", character)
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

-------------------------------------------------------------------------------
-- Calling a job off (not the player's fault)
-------------------------------------------------------------------------------

local function cancelOrder(character, order)
	local freelance = manager("FB2FreelanceManager")
	if freelance == nil then
		return
	end
	local ok, cancelled = pcall(function()
		return freelance:TryCancelFreelanceOrderByEntityId(character:GetEntityId())
	end)
	if not (ok and cancelled) then
		pcall(function()
			freelance:TryCancelFreelanceOrderByInstanceId(order.OrderInstanceId)
		end)
	end
end

local function callOff(character, buffId, order)
	job.checked = true
	job.calledOff = true
	-- No reason to go in any more. A worker already indoors keeps the pass to walk out.
	if (job.doorGranted or heldDoor ~= nil) and not isIndoors(character) then
		local holder = heldDoor and findCharacter(heldDoor.worker) or nil
		revokeDoorPass(holder or character)
		job.doorGranted = false
		heldDoor = nil
	end
	postNotice(character, buffId)
	cancelOrder(character, order)
	print("[BlueCollar] Job called off: " .. buffId)
end

-------------------------------------------------------------------------------
-- Cleaning reviews
-------------------------------------------------------------------------------

-- Every finished clean gets its own review two hours later, even when jobs overlap. This queue
-- delivers the verdict. The review buff is only the "cleaning finished" notice: a finish script
-- on it never delivered anything in testing (2026-12-04). It does survive a save though, so after
-- a reload an active review buff is turned back into a queued review (see restoreReviews).
local function giveCleanReview(character, template)
	local needed = CLEAN_REVIEW[template]
	if needed == nil then
		return
	end
	local reviewBuff = REVIEW_BUFF_PREFIX .. needed
	postNotice(character, reviewBuff)
	local review = { level = needed, worker = character:GetEntityId(), buff = reviewBuff }
	local now = gameMinute()
	if now ~= nil then
		review.at = now + REVIEW_DELAY_MINUTES
	else
		review.whenBuffEnds = true -- no clock: deliver when the two-hour review buff runs out
	end
	reviewQueue[#reviewQueue + 1] = review
	print("[BlueCollar] Cleaning review scheduled in 2 hours. Housework line is " .. needed .. ". Queue has " .. #reviewQueue)
end

local function reviewQueued(workerId, reviewBuff)
	for _, review in ipairs(reviewQueue) do
		if review.buff == reviewBuff and sameId(review.worker, workerId) then
			return true
		end
	end
	return false
end

-- Lua state does not survive loading a save, but the review buffs do. Each one still running
-- becomes a review delivered when it runs out. Overlapping reviews of the same level share one
-- buff, so only the newest of those can be restored. Each Zoi in the household is checked the
-- first time they are played after a load.
local function restoreReviews(character)
	local workerId = idValue(character:GetEntityId())
	if workerId == nil or reviewsRestored[workerId] then
		return
	end
	reviewsRestored[workerId] = true
	for _, level in pairs(CLEAN_REVIEW) do
		local reviewBuff = REVIEW_BUFF_PREFIX .. level
		if hasBuff(character, reviewBuff) and not reviewQueued(workerId, reviewBuff) then
			reviewQueue[#reviewQueue + 1] = { level = level, worker = character:GetEntityId(), buff = reviewBuff, whenBuffEnds = true }
			print("[BlueCollar] Restored a pending cleaning review from the save. Housework line is " .. level)
		end
	end
end

local function deliverReview(worker, review)
	local level = houseworkLevel(worker)
	print("[BlueCollar] Cleaning review delivered. Housework=" .. tostring(level) .. " needs=" .. review.level)
	if level ~= nil and level < review.level then
		postNotice(worker, "BC_Buff_CleanUnhappy")
		addCurrency(worker, REVIEW_FEE)
	else
		postNotice(worker, "BC_Buff_CleanPleased")
	end
end

local function settleReviews(character)
	if #reviewQueue == 0 then
		return
	end
	local now = gameMinute()
	local waiting = {}
	for _, review in ipairs(reviewQueue) do
		local worker = findCharacter(review.worker) or character
		local due
		if review.whenBuffEnds then
			due = not hasBuff(worker, review.buff)
		else
			due = now ~= nil and now >= review.at
		end
		if due then
			deliverReview(worker, review)
		else
			waiting[#waiting + 1] = review
		end
	end
	reviewQueue = waiting
end

-- The final cleaning task's success script adds BC_Buff_CleanStepDone, usually a moment after the
-- order has ended, so the cleaning job is remembered for a while after it ends. The review is
-- given as soon as the signal arrives, whatever the worker is doing by then: waiting for no job
-- to be active held the review back when another job was taken straight away, and a new
-- cleaning job replaced the old one before its signal was read.
local function takeCleanSignal(character)
	if character ~= nil and hasBuff(character, CLEAN_SIGNAL_BUFF) then
		removeBuff(character, CLEAN_SIGNAL_BUFF)
		return true
	end
	return false
end

local function noteCleanSignal(character, seconds)
	-- The signal lands on the worker, who may no longer be the Zoi being played.
	local worker = cleanVisit ~= nil and findCharacter(cleanVisit.worker) or nil
	local signalled = takeCleanSignal(character)
	if worker ~= nil and not sameId(worker:GetEntityId(), character:GetEntityId()) then
		signalled = takeCleanSignal(worker) or signalled
	end
	if signalled and cleanVisit ~= nil and not cleanVisit.calledOff and not cleanVisit.reviewed then
		cleanVisit.reviewed = true
		print("[BlueCollar] Final cleaning task finished")
		giveCleanReview(worker or character, cleanVisit.template)
	end
	if job ~= nil and isCleaningJob(job.template) then
		if cleanVisit == nil or cleanVisit.key ~= job.key then
			cleanVisit = { key = job.key, template = job.template, worker = job.worker }
		end
		cleanVisit.calledOff = job.calledOff
		cleanVisit.wait = CLEAN_SIGNAL_WAIT_SECONDS
	elseif cleanVisit ~= nil then
		cleanVisit.wait = cleanVisit.wait - seconds
		if cleanVisit.wait <= 0 then
			cleanVisit = nil
		end
	end
end

-------------------------------------------------------------------------------
-- Freelance rating
-------------------------------------------------------------------------------

-- Freelance totals as plain numbers, so a snapshot taken at the start of a job stays fixed.
local function freelanceStats(character)
	local career = characterComponent(character, "Career")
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
	local career = characterComponent(character, "Career")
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
--   failed any other way (ran out of time, ruined appliance): left as the game scored it.
-- Returns true when the job was completed.
local function settleRating(character, before, calledOff)
	if before == nil then
		print("[BlueCollar] Freelance statistics were not readable when the job started")
		return false
	end
	local after = freelanceStats(character)
	if after == nil then
		print("[BlueCollar] Freelance statistics were not readable")
		return false
	end
	if calledOff then
		if after.failed > before.failed then
			writeStat(character, "TotalFailedOrders", before.failed)
		end
		if after.rating ~= before.rating then
			writeStat(character, "AverageRating", before.rating)
		end
		print(string.format("[BlueCollar] Called-off job left out of the rating (%.2f kept)", before.rating))
		return false
	end
	if after.completed <= before.completed then
		return false
	end
	local previous = before.completed + before.failed
	local updated = math.min(1, (before.rating * previous + 1) / (previous + 1))
	writeStat(character, "AverageRating", updated)
	print(string.format("[BlueCollar] Rating %.2f -> %.2f across %d orders", after.rating, updated, previous + 1))
	return true
end

-- A first completed Blue Collar job earns the same milestone as a first delivery, unless the Zoi
-- already has it from another freelance job.
local function grantFirstJobMilestone(character)
	local memory = characterComponent(character, "Memory")
	if memory == nil then
		return
	end
	local ok, has = pcall(function()
		return memory:HasMilestone(FIRST_JOB_MILESTONE)
	end)
	if not ok or has == true then
		return
	end
	-- The supported way is the data-script command (Command AddMilestone, S1 = milestone id),
	-- which is what the game's own scripts use. Calling the component directly is the fallback.
	local added, problem = executeOnSelf(character, "AddMilestone", function(execute)
		execute.S1 = FIRST_JOB_MILESTONE
	end, function(context, execute)
		inzoi.B2Script_Memory.Execute_AddMilestone(context, execute)
	end)
	if not added then
		local direct, directProblem = pcall(function()
			memory:AddMilestone(FIRST_JOB_MILESTONE, character:GetEntityId(), "None")
		end)
		if direct then
			added = true
		else
			problem = tostring(problem) .. " / " .. tostring(directProblem)
		end
	end
	local confirmed = false
	pcall(function()
		confirmed = memory:HasMilestone(FIRST_JOB_MILESTONE) == true
	end)
	print("[BlueCollar] First freelance job milestone given: " .. tostring(added) .. ", now held: " .. tostring(confirmed) .. (added and "" or (" (" .. tostring(problem) .. ")")))
end

-------------------------------------------------------------------------------
-- Job listings
-------------------------------------------------------------------------------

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
		parts[#parts + 1] = orderId .. ":" .. startHour .. ":" .. endHour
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
		print("[BlueCollar] Listings for day " .. day .. ": " .. listed .. " of " .. #SCHEDULED_ORDERS .. " jobs open today. " .. scheduleText)
	end
	sendToClient(character, "bc_schedule", scheduleText)
end

-------------------------------------------------------------------------------
-- The job
-------------------------------------------------------------------------------

-- Keeps the "at the client's home" flag on the worker while inside the house, which is what makes
-- the job's actions available. Returns a note for the place log.
local function setAtClient(character, inside, seconds)
	if inside then
		job.buffTimer = job.buffTimer - seconds
		if job.buffTimer <= 0 then
			local problem = addBuff(character, AT_CLIENT_BUFF)
			job.buffTimer = AT_CLIENT_REFRESH_SECONDS
			job.flagged = true
			return problem or "inside"
		end
		return "inside"
	end
	if job.flagged then
		removeBuff(character, AT_CLIENT_BUFF)
		job.flagged = false
		job.buffTimer = 0
	end
	return "not-inside"
end

-- Prints where the worker is relative to the job house, whenever that changes.
local function logPlace(character, siteId, inside, note)
	local located = "?"
	pcall(function()
		located = describe(character:GetLocatedSiteId()) .. " (" .. tostring(character:GetLocatedSiteDtId()) .. ")"
	end)
	local line = "[BlueCollar] job=" .. describe(siteId) .. " (" .. tostring(siteDataId(siteId)) .. ") here=" .. located .. " inside=" .. tostring(inside) .. " buff=" .. note
	if line ~= lastPlaceLog then
		print(line)
		lastPlaceLog = line
	end
end

local function startJob(character, order, key, siteId)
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
	print("[BlueCollar] Job " .. job.template .. " at " .. describe(siteId) .. " (" .. tostring(siteDataId(siteId)) .. "), home=" .. describe(playerHome(character)))
	if ownHomeJob(character, siteId) then
		callOff(character, "BC_Buff_PrankJob", order)
	end
end

local function endJob(fallbackCharacter)
	if job == nil then
		return
	end
	local worker = findCharacter(job.worker) or fallbackCharacter
	if worker ~= nil and job.flagged then
		removeBuff(worker, AT_CLIENT_BUFF)
	end
	clearMark(worker)
	job = nil
end

-- The order has ended (completed, failed or cancelled).
local function finishJob(character, seconds)
	updateHeldDoor(seconds)
	noteCleanSignal(character, seconds)
	if job ~= nil then
		local worker = findCharacter(job.worker) or character
		if settleRating(worker, job.statsBefore, job.calledOff) then
			restoreFixtures(job, worker)
			grantFirstJobMilestone(worker)
		end
	end
	endJob(character)
end

-- A lot is judged by what is on it. No objects: the client gave the wrong address. Objects but not
-- the one the job needs: the client changed their mind. Otherwise the job goes ahead, so a house
-- built on a lot that used to be empty can still take a job. Waits a second for the lot to load.
local function checkHouse(character, order, siteId, seconds)
	local seen = 0
	forEachSiteObject(siteId, function()
		seen = seen + 1
	end)
	if seen == 0 then
		job.emptyWait = (job.emptyWait or 0) + seconds
		if job.emptyWait >= 1 then
			callOff(character, "BC_Buff_WrongAddress", order)
		end
	elseif not requirementsMet(job.template, siteId) then
		job.missingWait = (job.missingWait or 0) + seconds
		if job.missingWait >= 1 then
			print("[BlueCollar] Required object missing at " .. tostring(siteDataId(siteId)) .. " among " .. seen .. " objects")
			callOff(character, "BC_Buff_ChangedMind", order)
		end
	else
		job.checked = true
	end
end

-- A botched repair ruined the client's appliance: the job fails on the spot, as if it had run out
-- of time, and the client charges a fee like an unhappy cleaning review.
local function failRuinedRepair(character, order)
	job.ruined = true
	postNotice(character, "BC_Buff_RepairRuined")
	addCurrency(character, RUINED_FEE)
	local freelance = manager("FB2FreelanceManager")
	local failed = freelance ~= nil and pcall(function()
		freelance:OnOrderExpired(order.OrderInstanceId)
	end)
	print("[BlueCollar] The repair ruined the appliance. Job failed: " .. tostring(failed))
end

local function updateActiveJob(character, order, seconds)
	local key = tostring(idValue(order.OrderInstanceId) or order.TemplateId)
	if job ~= nil and job.key ~= key then
		endJob(character)
	end
	local siteId = clientSite(order)
	if job == nil then
		startJob(character, order, key, siteId)
	end
	noteCleanSignal(character, seconds)
	if job.calledOff then
		cancelOrder(character, order) -- keep trying until the order is gone
		return
	end
	if job.ruined then
		return -- the game closes the failed order on its next update
	end
	markSite(character, siteId, seconds)
	local onSite = standingAt(character, siteId)
	local arrived = goCompleted(character, order)
	if onSite and not job.checked then
		checkHouse(character, order, siteId, seconds)
		if job.calledOff then
			return
		end
	end
	-- The doors open only once the house has passed the checks, so a called-off job never lets
	-- the worker into a stranger's home.
	updateJobDoor(character, siteId, (onSite or arrived) and job.checked, seconds)
	-- Only once the house has passed the checks, so a job that is called off does not leave the
	-- client with a fixture that was broken for nothing.
	if onSite and job.checked then
		if isCleaningJob(job.template) and isIndoors(character) then
			prepareCleanHouse(character, siteId)
		end
		prepareRepair(order, character, siteId)
	end
	if checkBrokenFixtures(seconds) then
		failRuinedRepair(character, order)
		return
	end
	local atClient = arrived and indoorsAt(character, siteId)
	logPlace(character, siteId, atClient, setAtClient(character, atClient, seconds))
end

-- Runs once after a game loads: a game saved during a job can come back with the vanilla door
-- bypass buff (a full day long) and nothing left in this script to take it away.
local function startupChecks(character, order)
	if startupChecked then
		return
	end
	startupChecked = true
	if order == nil and hasBuff(character, "Ignore_Door_Permission") then
		print("[BlueCollar] Removing a door pass left over from a saved job")
		revokeDoorPass(character)
	end
end

local function update(seconds)
	local character = possessedCharacter()
	if character == nil then
		report("no-character", "The player character was not found")
		endJob(nil)
		return
	end
	settleReviews(character)
	updateSchedule(character, seconds)
	local order = activeOrder(character)
	startupChecks(character, order)
	restoreReviews(character)
	if order == nil and job ~= nil and not sameId(job.worker, character:GetEntityId()) then
		-- The player switched to another Zoi in the household while the worker's job is still
		-- running. The job is kept, so it carries on (with its rating snapshot) when the player
		-- switches back, and is settled properly if it ends in the meantime.
		local worker = findCharacter(job.worker)
		if worker ~= nil and activeOrder(worker) ~= nil then
			clearMark(character)
			updateHeldDoor(seconds)
			noteCleanSignal(character, seconds)
			return
		end
	end
	if order == nil then
		finishJob(character, seconds)
	else
		updateActiveJob(character, order, seconds)
	end
end

-------------------------------------------------------------------------------
-- Lifecycle
-------------------------------------------------------------------------------

-- Loading another save must not carry anything over, or entity ids from the old game would be
-- used against Zois in the new one.
local function resetState()
	job = nil
	heldDoor = nil
	doorMode = nil
	markedSite = nil
	markerTimer = 0
	cleanVisit = nil
	preparedOrders = {}
	reviewQueue = {}
	reviewsRestored = {}
	lastPlaceLog = ""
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
	local ok, problem = pcall(update, seconds)
	if not ok then
		print("[BlueCollar] Job update failed: " .. tostring(problem))
	end
end

---@param self table
---@param owner FB2TimeManager
function M.on_end(self, owner)
	pcall(endJob, nil)
	resetState()
end

return M
