local M = {}

local STUDY = {
	BlueCollar_StudyPlumbing = "plumbing",
	BlueCollar_StudyElectrical = "electrical",
}

local REPAIR = {
	Object_SinkBowl01_Repair = true,
	Object_Washstand01_Repair = true,
	Object_Toilet01_Repair = true,
}

local TAKE_CALLS = "BlueCollar_TakePlumbingCalls"
local VISIT_TEMPLATE = "BlueCollar_PlumbingVisit"
local TASK_MINUTES = 120

local Store = { workers = {} }
local elapsed = 0
local playingBag = nil
local playingSeconds = 0

local function cli(command)
	return inzoi.cli.execute(command)
end

local function payload(data)
	if type(data) == "table" then
		return data
	end
	if type(data) ~= "string" or data == "" then
		return nil
	end
	return data
end

local function field(source, key)
	local data = payload(source)
	if type(data) == "table" then
		return data[key]
	end
	if type(data) ~= "string" then
		return nil
	end
	local text = data:match('"' .. key .. '"%s*:%s*"([^"]*)"')
	if text then
		return text
	end
	local number = data:match('"' .. key .. '"%s*:%s*(%-?%d+)')
	if number then
		return tonumber(number)
	end
	return nil
end

local function eachObject(source)
	local data = payload(source)
	local list = {}
	if type(data) == "table" then
		local rows = data.sites or data.objects or data
		if type(rows) ~= "table" then
			return list
		end
		for _, row in ipairs(rows) do
			list[#list + 1] = row
		end
		return list
	end
	if type(data) ~= "string" then
		return list
	end
	for obj in data:gmatch("{[^{}]*}") do
		list[#list + 1] = obj
	end
	return list
end

local function toast(message)
	cli("toast.show message='" .. message:gsub("'", "") .. "' lifetime=7 immediate=true")
end

local function nowMinutes()
	local ok, _, data = cli("environment.get_time")
	if not ok then
		return nil
	end
	local day = tonumber(field(data, "day")) or 0
	local hour = tonumber(field(data, "hour")) or 0
	local minute = tonumber(field(data, "minute")) or 0
	return day * 1440 + hour * 60 + minute, hour, minute
end

local function clockText(absMinutes)
	local minuteOfDay = absMinutes % 1440
	local hour = math.floor(minuteOfDay / 60)
	local minute = minuteOfDay % 60
	return string.format("%d:%02d", hour, minute)
end

local function worker(id)
	local key = tostring(id)
	local row = Store.workers[key]
	if row == nil then
		row = { certificates = {}, takingCalls = false }
		Store.workers[key] = row
	end
	if row.certificates == nil then
		row.certificates = {}
		if row.certified == true then
			row.certificates.plumbing = true
		end
	end
	return row
end

local function possessedId()
	local ok, _, data = cli("entity.get_possessed")
	if not ok then
		return nil
	end
	return tonumber(field(data, "entity_id"))
end

local function currentSite()
	local ok, _, data = cli("site.get_visitors")
	if not ok then
		return nil, nil
	end
	return field(data, "site_id"), data
end

local function pickSite(currentId)
	local ok, _, data = cli("world.get_loaded_sites")
	if not ok then
		return nil, nil
	end
	local fallbackId, fallbackName = nil, nil
	for _, row in ipairs(eachObject(data)) do
		local id = field(row, "id")
		local name = field(row, "l10n")
		if id and id ~= "" then
			fallbackId = fallbackId or id
			fallbackName = fallbackName or name or id
			if id ~= currentId then
				return id, name or id
			end
		end
	end
	return fallbackId, fallbackName
end

local function houseworkLevel(id)
	local ok, _, data = cli("skill.get_all entity_id=" .. tostring(id))
	if not ok then
		return 0
	end
	local text = type(data) == "string" and data or ""
	local level = text:match('"id"%s*:%s*"Housework"[^}]-"level"%s*:%s*(%d+)')
	if type(data) == "table" and type(data.skills) == "table" then
		for _, skill in ipairs(data.skills) do
			if skill.id == "Housework" then
				return tonumber(skill.level) or 0
			end
		end
	end
	return tonumber(level) or 0
end

local function payFor(id)
	return 100 + houseworkLevel(id) * 15
end

local function fixtureLabel()
	if math.random(2) == 1 then
		return "sink"
	end
	return "washstand"
end

local function businessWhen(absNow)
	local offset = math.random(60, 1440)
	local when = absNow + offset
	local minuteOfDay = when % 1440
	if minuteOfDay < 8 * 60 then
		when = when - minuteOfDay + 8 * 60
	elseif minuteOfDay >= 18 * 60 then
		when = when - minuteOfDay + 1440 + 8 * 60
	end
	if when < absNow + 60 then
		when = absNow + 60
		minuteOfDay = when % 1440
		if minuteOfDay >= 18 * 60 then
			when = when - minuteOfDay + 1440 + 8 * 60
		end
	end
	if when > absNow + 1440 then
		when = absNow + 1440
		minuteOfDay = when % 1440
		if minuteOfDay >= 18 * 60 or minuteOfDay < 8 * 60 then
			when = when - minuteOfDay + 17 * 60
		end
	end
	return when
end

local function prepareVisit(id, offer)
	local dayStart = math.floor(offer.when / 1440) * 1440
	local todayStart = math.floor(nowMinutes() / 1440) * 1440
	local days = math.max(0, math.floor((dayStart - todayStart) / 1440))
	local hour = math.floor((offer.when % 1440) / 60)
	local scripts = '[{"IfType":"If","Conditions":[],"Executes":[{"BaseObject":"Self","Command":"CreateSiteEvent","S1":"BlueCollar_PlumbingVisit","S2":"DaysFromNow","F1":' .. days .. ',"F2":' .. hour .. ',"Prob":1}]}]'
	cli("data.patch method=Override query=Script_ChoiceCard[Id=BlueCollar_AcceptPlumbing].Scripts value='" .. scripts .. "'")
	local entityManager = inzoi.getB2Manager("FB2EntityManager")
	local timeManager = inzoi.getB2Manager("FB2TimeManager")
	local siteEvents = inzoi.getB2Manager("FB2SiteEventManager")
	if entityManager == nil or timeManager == nil or siteEvents == nil then
		return
	end
	local character = entityManager:FindCharacter(id)
	if character == nil then
		return
	end
	local nowTicks = timeManager:GetCurrentTicks()
	local startTicks = timeManager:CalcDateTimeAfterGameTime(nowTicks, offer.when - nowMinutes())
	local param = inzoi.FB1SiteEventSettingParam()
	param.SiteEventTemplateId = VISIT_TEMPLATE
	param.ScheduleInfoId = VISIT_TEMPLATE
	param.SiteId = offer.siteId
	param.HostEntityId = character:GetEntityId()
	param.EventStartTime = startTicks
	param.EventEndTime = timeManager:CalcDateTimeAfterGameTime(startTicks, TASK_MINUTES)
	param.RepeatingSubscriptionId = 0
	param.bIsPlayerCreated = true
	param.CustomEventName = "Plumbing job"
	siteEvents:SetCachedPendingRandomEventParam(character:GetEntityId(), param)
	local context = inzoi.FB2ScriptContext()
	context.SelfEntityId = character:GetEntityId()
	local execute = inzoi.FB1Execute()
	execute.S1 = "BlueCollar_PlumbingOffer"
	execute.Command = inzoi.EB1ExecuteType.OpenChoiceCardPopup
	inzoi.FB2Script_System.Execute_OpenChoiceCardPopup(context, execute)
end

local function tryOffer(id, row)
	if row.takingCalls ~= true or row.certificates.plumbing ~= true then
		return
	end
	if row.offer ~= nil or row.job ~= nil then
		return
	end
	local absNow = nowMinutes()
	if absNow == nil then
		return
	end
	local minuteOfDay = absNow % 1440
	if minuteOfDay < 8 * 60 or minuteOfDay >= 19 * 60 then
		return
	end
	if row.nextOfferAt ~= nil and absNow < row.nextOfferAt then
		return
	end
	local currentId = currentSite()
	local siteId, siteName = pickSite(currentId)
	if siteId == nil then
		row.nextOfferAt = absNow + 5
		return
	end
	row.nextOfferAt = absNow + 45
	local fixture = fixtureLabel()
	local pay = payFor(id)
	local when = businessWhen(absNow)
	row.offer = {
		siteId = siteId,
		siteName = siteName,
		fixture = fixture,
		pay = pay,
		when = when,
		expires = absNow + 30,
		tasks = 1,
	}
	local opened = pcall(prepareVisit, id, row.offer)
	toast("Plumbing request: " .. fixture .. " at " .. siteName .. " around " .. clockText(when) .. ". Pay " .. pay .. ".")
	if not opened then
		print("[BlueCollar] choice card did not open")
	end
end

local function adoptVisit(id, row)
	if row.offer == nil or row.job ~= nil then
		return
	end
	local entityManager = inzoi.getB2Manager("FB2EntityManager")
	local siteEvents = inzoi.getB2Manager("FB2SiteEventManager")
	if entityManager == nil or siteEvents == nil then
		return
	end
	local character = entityManager:FindCharacter(id)
	if character == nil then
		return
	end
	local ok, events = pcall(function()
		return siteEvents:GetJoinedSiteEvents(siteEvents, character:GetEntityId())
	end)
	if not ok or type(events) ~= "table" then
		return
	end
	for _, event in pairs(events) do
		if type(event) == "table" and event.EventDtId == VISIT_TEMPLATE then
			local offer = row.offer
			row.job = {
				siteId = event.SiteId or offer.siteId,
				siteName = offer.siteName,
				fixture = offer.fixture,
				pay = offer.pay,
				when = offer.when,
				tasks = offer.tasks or 1,
				announced = false,
				faultForced = false,
			}
			row.offer = nil
			toast("Plumbing job accepted for " .. clockText(row.job.when) .. ". It is on your calendar. Walk there, or use the travel prompt if you want the shortcut.")
			return
		end
	end
end

local function expireOffer(row)
	if row.offer == nil then
		return
	end
	local absNow = nowMinutes()
	if absNow ~= nil and absNow >= row.offer.expires then
		row.offer = nil
		toast("The client hired someone else.")
	end
end

local function breakFixture(fixture)
	local ok, _, data = cli("entity.scan_objects radius=25 direction=all limit=40")
	if not ok then
		return false
	end
	local manager = inzoi.getB2Manager("FB2EntityManager")
	if manager == nil then
		return false
	end
	local fallback = nil
	for _, row in ipairs(eachObject(data)) do
		local name = tostring(field(row, "name") or "")
		local lowered = name:lower()
		local wanted = lowered:find(fixture, 1, true) or lowered:find("sink", 1, true) or lowered:find("wash", 1, true) or lowered:find("toilet", 1, true)
		if wanted then
			local objectId = tonumber(field(row, "entity_id"))
			if objectId ~= nil then
				fallback = fallback or objectId
				if fixture == "sink" and lowered:find("sink", 1, true) then
					fallback = objectId
					break
				end
				if fixture == "washstand" and lowered:find("wash", 1, true) then
					fallback = objectId
					break
				end
			end
		end
	end
	if fallback == nil then
		return false
	end
	local object = manager:FindGameObject(fallback)
	if object == nil then
		return false
	end
	local state = object:GetComponent(inzoi.EB2ComponentType.State)
	if state == nil then
		return false
	end
	state:ChangeState("Broken", "Broken")
	return true
end

local function updateJob(id, row)
	if row.job == nil then
		return
	end
	local absNow = nowMinutes()
	if absNow == nil then
		return
	end
	local job = row.job
	if absNow < job.when then
		return
	end
	if absNow >= job.when + (job.tasks or 1) * TASK_MINUTES then
		row.job = nil
		toast("You missed the plumbing appointment. The client hired someone else.")
		return
	end
	local siteId = currentSite()
	if job.announced ~= true then
		job.announced = true
		toast("The plumbing job at " .. job.siteName .. " is ready. Walk there if you want the long way. The visit does not pull you over.")
	end
	if siteId ~= job.siteId then
		return
	end
	if job.faultForced ~= true then
		job.faultForced = true
		local broke = breakFixture(job.fixture)
		if broke then
			toast("The " .. job.fixture .. " is leaking. Repair it before the appointment ends.")
		else
			toast("Look for the " .. job.fixture .. " and repair it if the repair action is available.")
		end
	end
end

local function finishComputerAction(row, bag)
	if bag ~= TAKE_CALLS then
		return
	end
	if row.certificates.plumbing ~= true then
		toast("Study for a plumbing certification on a home computer before taking calls.")
		return
	end
	row.takingCalls = not row.takingCalls
	if row.takingCalls then
		toast("You are taking plumbing calls.")
	else
		toast("You stopped taking plumbing calls.")
	end
end

local function onBagEnded(row, bag, seconds)
	if seconds < 5 then
		return
	end
	local certificate = STUDY[bag]
	if certificate ~= nil then
		if row.certificates[certificate] ~= true then
			row.certificates[certificate] = true
			toast(certificate .. " certificate earned.")
		end
		return
	end
	finishComputerAction(row, bag)
end

local function onRepairEnded(id, row, bag, seconds)
	if seconds < 3 or row.job == nil or REPAIR[bag] ~= true then
		return
	end
	local siteId = currentSite()
	if siteId ~= row.job.siteId then
		return
	end
	local pay = row.job.pay or 100
	row.job = nil
	cli("currency.add_money amount=" .. tostring(pay))
	toast("Repair finished. You were paid " .. pay .. ".")
end

local function readInteraction()
	local ok, _, data = cli("interaction.get_current")
	if not ok then
		return nil, nil
	end
	local bag = field(data, "interaction_bag_id")
	local state = field(data, "state")
	if bag == "" then
		bag = nil
	end
	return bag, state
end

local function tickPossessed(id)
	local row = worker(id)
	local bag, state = readInteraction()
	if bag ~= nil and state == "Playing" then
		if bag ~= playingBag then
			playingBag = bag
			playingSeconds = 0
		end
		playingSeconds = playingSeconds + 1
	elseif playingBag ~= nil then
		local finished = playingBag
		local seconds = playingSeconds
		playingBag = nil
		playingSeconds = 0
		onBagEnded(row, finished, seconds)
		onRepairEnded(id, row, finished, seconds)
	end
	adoptVisit(id, row)
	expireOffer(row)
	tryOffer(id, row)
	updateJob(id, row)
end

---@param self table
---@param character FB2Character
---@param dt number
function M.on_tick(self, character, dt)
	if character == nil or inzoi.entity == nil or not inzoi.entity.is_possessed(character:GetEntityId()) then
		return
	end
	elapsed = elapsed + (dt or 0)
	if elapsed < 1 then
		return
	end
	elapsed = 0
	local id = possessedId()
	if id == nil then
		return
	end
	tickPossessed(id)
end

function M.on_savegame(self)
	return Store
end

function M.on_loadgame(self, first, second)
	local data = first
	if type(second) == "table" then
		data = second
	end
	if type(data) == "table" and type(data.workers) == "table" then
		Store = data
	end
end

return M
