-- Blue Collar: certificates, plumbing call-outs and pay.
-- Menu actions, the phone call, the choice card and the site event are data patches (Content/JsonPatch).
-- This controller keeps the per-Zoi career state, talks to the data through hidden flag buffs and
-- reacts to game events.

local M = {}

local CONFIG = {
	studySessionsNeeded = 3,
	callsOpenMinute = 7 * 60,
	callsCloseMinute = 16 * 60,
	minLeadMinutes = 30,
	maxLeadMinutes = 24 * 60,
	firstCallDelay = { 60, 180 },
	callGap = { 220, 280 },
	missedCallMinutes = 120,
	earlyArrivalMinutes = 60,
	callOutFeeRatio = 0.2,
	tickSeconds = 2,
}

local FLAG = {
	plumbingReady = "BC_Buff_PlumbingExamReady",
	plumbingCertified = "BC_Buff_PlumbingCertified",
	electricalReady = "BC_Buff_ElectricalExamReady",
	electricalCertified = "BC_Buff_ElectricalCertified",
}

local SIGNAL = {
	accepted = "BC_Buff_JobAccepted",
	declined = "BC_Buff_JobDeclined",
	arrived = "BC_Buff_JobArrived",
	visitEnded = "BC_Buff_JobVisitEnded",
}

local STUDY_BAGS = {
	BC_Computer_StudyPlumbing = "plumbing",
	BC_Laptop_StudyPlumbing = "plumbing",
	BC_Computer_StudyElectrical = "electrical",
	BC_Laptop_StudyElectrical = "electrical",
}

local EXAM_BAGS = {
	BC_Computer_ObtainPlumbing = "plumbing",
	BC_Laptop_ObtainPlumbing = "plumbing",
	BC_Computer_ObtainElectrical = "electrical",
	BC_Laptop_ObtainElectrical = "electrical",
}

local MARKETING = {
	BC_Buff_MarketingHeavy = "heavy",
	BC_Buff_MarketingModerate = "moderate",
	BC_Buff_MarketingMinimal = "minimal",
	BC_Buff_MarketingOff = "none",
}

-- One shared budget. maxCalls is the cap inside the 8 AM to 5 PM window.
local TIERS = {
	none = { cost = 0, maxCalls = 0 },
	minimal = { cost = 30, maxCalls = 1, gap = { 480, 540 } },
	moderate = { cost = 50, maxCalls = 2, gap = { 220, 280 } },
	heavy = { cost = 100, maxCalls = 5, gap = { 40, 70 } },
}

-- Must match FIXTURES in BlueCollarTools/build_data.py.
local FIXTURES = {
	Sink = { label = "kitchen sink", tag = "SinkBowl_Check", repair = "Object_SinkBowl01_Repair", basePay = 400, hours = 2 },
	Washstand = { label = "bathroom tap", tag = "Washstand_Check", repair = "Object_Washstand01_Repair", basePay = 340, hours = 2 },
	Toilet = { label = "toilet", tag = "Toilet_Check", repair = "Object_Toilet01_Repair", basePay = 480, hours = 3 },
}
local FIXTURE_ORDER = { "Sink", "Washstand", "Toilet" }

-- Must match SLOTS in BlueCollarTools/build_data.py.
local SLOTS = {
	{ id = "Hour08", days = 0, hour = 8, spoken = "at 8 AM" },
	{ id = "Hour10", days = 0, hour = 10, spoken = "at 10 AM" },
	{ id = "Hour12", days = 0, hour = 12, spoken = "at noon" },
	{ id = "Hour14", days = 0, hour = 14, spoken = "at 2 PM" },
	{ id = "Hour16", days = 0, hour = 16, spoken = "at 4 PM" },
}

local CHILD_AGE_WORDS = { "Infant", "Baby", "Toddler", "Child", "Teen" }

local Store = { version = 1, workers = {}, offer = nil, job = nil }
local subscriptions = {}
local elapsed = 0

---------------------------------------------------------------------------
-- JSON (CLI commands return their data as a JSON string)
---------------------------------------------------------------------------

local function decodeJson(text)
	if type(text) == "table" then
		return text
	end
	if type(text) ~= "string" or text == "" then
		return nil
	end
	local index = 1
	local readValue

	local function skipSpace()
		index = text:find("[^%s]", index) or #text + 1
	end

	local function readString()
		local parts = {}
		index = index + 1
		while index <= #text do
			local char = text:sub(index, index)
			if char == '"' then
				index = index + 1
				return table.concat(parts)
			end
			if char == "\\" then
				local escape = text:sub(index + 1, index + 1)
				local map = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" }
				if escape == "u" then
					local code = tonumber(text:sub(index + 2, index + 5), 16) or 63
					parts[#parts + 1] = code < 128 and string.char(code) or "?"
					index = index + 6
				else
					parts[#parts + 1] = map[escape] or escape
					index = index + 2
				end
			else
				parts[#parts + 1] = char
				index = index + 1
			end
		end
		error("unterminated string")
	end

	function readValue()
		skipSpace()
		local char = text:sub(index, index)
		if char == "{" then
			local result = {}
			index = index + 1
			skipSpace()
			if text:sub(index, index) == "}" then
				index = index + 1
				return result
			end
			while true do
				skipSpace()
				local key = readString()
				skipSpace()
				index = index + 1
				result[key] = readValue()
				skipSpace()
				local separator = text:sub(index, index)
				index = index + 1
				if separator == "}" then
					return result
				end
			end
		elseif char == "[" then
			local result = {}
			index = index + 1
			skipSpace()
			if text:sub(index, index) == "]" then
				index = index + 1
				return result
			end
			while true do
				result[#result + 1] = readValue()
				skipSpace()
				local separator = text:sub(index, index)
				index = index + 1
				if separator == "]" then
					return result
				end
			end
		elseif char == '"' then
			return readString()
		elseif text:sub(index, index + 3) == "true" then
			index = index + 4
			return true
		elseif text:sub(index, index + 4) == "false" then
			index = index + 5
			return false
		elseif text:sub(index, index + 3) == "null" then
			index = index + 4
			return nil
		end
		local number = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", index)
		if number == nil or number == "" then
			error("unexpected character at " .. index)
		end
		index = index + #number
		return tonumber(number)
	end

	local ok, result = pcall(readValue)
	if ok then
		return result
	end
	print("[BlueCollar] JSON parse failed: " .. tostring(result))
	return nil
end

---------------------------------------------------------------------------
-- Engine helpers
---------------------------------------------------------------------------

local function cli(command)
	local ok, success, message, data = pcall(inzoi.cli.execute, command)
	if not ok then
		print("[BlueCollar] CLI error: " .. command .. " -> " .. tostring(success))
		return false, nil
	end
	if not success then
		print("[BlueCollar] CLI failed: " .. command .. " -> " .. tostring(message))
		return false, nil
	end
	return true, decodeJson(data)
end

local function quote(text)
	local escaped = tostring(text):gsub('"', "'")
	return '"' .. escaped .. '"'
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

local function toList(value)
	local list = {}
	if type(value) == "table" then
		for _, item in ipairs(value) do
			list[#list + 1] = item
		end
		if #list == 0 then
			for _, item in pairs(value) do
				list[#list + 1] = item
			end
		end
		return list
	end
	if value == nil then
		return list
	end
	local ok, count = pcall(function()
		return value:Num()
	end)
	if ok and type(count) == "number" then
		for position = 0, count - 1 do
			local found, item = pcall(function()
				return value[position]
			end)
			if found and item ~= nil then
				list[#list + 1] = item
			end
		end
	end
	return list
end

local function randomBetween(range)
	return math.random(range[1], range[2])
end

local function nowMinutes()
	local time = manager("FB2TimeManager")
	if time ~= nil then
		local ok, day, hour, minute = pcall(function()
			return time:GetDay(), time:GetHour(), time:GetMinute()
		end)
		if ok and type(day) == "number" and type(hour) == "number" and type(minute) == "number" then
			return day * 1440 + hour * 60 + minute
		end
	end
	local ok, data = cli("environment.get_time")
	if ok and type(data) == "table" and data.day ~= nil then
		return data.day * 1440 + (data.hour or 0) * 60 + (data.minute or 0)
	end
	return nil
end

local function clockText(absolute, reference)
	local hour = math.floor((absolute % 1440) / 60)
	local minute = absolute % 60
	local suffix = hour < 12 and "AM" or "PM"
	local display = hour % 12
	if display == 0 then
		display = 12
	end
	local day = ""
	if reference ~= nil then
		local delta = math.floor(absolute / 1440) - math.floor(reference / 1440)
		day = delta <= 0 and "today " or (delta == 1 and "tomorrow " or "in " .. delta .. " days at ")
	end
	return string.format("%s%d:%02d %s", day, display, minute, suffix)
end

local function possessedId()
	local ok, data = cli("entity.get_possessed")
	if ok and type(data) == "table" then
		return tonumber(data.entity_id)
	end
	return nil
end

local function notify(text, entityId)
	print("[BlueCollar] " .. text)
	local shown = cli("toast.show message=" .. quote(text) .. " lifetime=8 immediate=true")
	if not shown and entityId ~= nil then
		pcall(inzoi.message.send_to_client, entityId, "bc_toast", text)
	end
end

local function setBuff(entityId, buffId, present)
	if present then
		cli(string.format("buff.add entity_id=%d buff_id=%s", entityId, buffId))
	else
		cli(string.format("buff.remove entity_id=%d buff_id=%s", entityId, buffId))
	end
end

local function skillLevel(entityId, skillId)
	local character = findCharacter(entityId)
	if character ~= nil then
		local ok, level = pcall(function()
			return character:GetComponent(inzoi.EB2ComponentType.Skill):GetSkillLevel(skillId)
		end)
		if ok and type(level) == "number" then
			return level
		end
	end
	local ok, data = cli("skill.get_all entity_id=" .. entityId)
	if ok and type(data) == "table" then
		for _, skill in ipairs(toList(data.skills)) do
			if skill.id == skillId then
				return tonumber(skill.level) or 0
			end
		end
	end
	return 0
end

local function payHousehold(entityId, amount)
	local character = findCharacter(entityId)
	local entities = manager("FB2EntityManager")
	if character ~= nil and entities ~= nil then
		local ok, paid = pcall(function()
			local household = entities:FindHousehold(character:GetHouseholdEntityId())
			local currency = household:GetComponent(inzoi.EB2ComponentType.Currency)
			return currency:AddCurrency(amount, inzoi.EB1TransactionReason.IncomeFreelance)
		end)
		if ok and paid ~= false then
			return true
		end
		print("[BlueCollar] Household currency payment failed: " .. tostring(paid))
	end
	return (cli("currency.add_money amount=" .. amount))
end

local function householdCurrency(entityId)
	local character = findCharacter(entityId)
	local entities = manager("FB2EntityManager")
	if character == nil or entities == nil then
		return nil
	end
	local ok, currency = pcall(function()
		local household = entities:FindHousehold(character:GetHouseholdEntityId())
		return household:GetComponent(inzoi.EB2ComponentType.Currency)
	end)
	if ok then
		return currency
	end
	return nil
end

local function chargeHousehold(entityId, amount)
	if amount <= 0 then
		return true
	end
	local currency = householdCurrency(entityId)
	if currency == nil then
		print("[BlueCollar] No household currency")
		return false
	end
	local ok, paid = pcall(function()
		return currency:AddCurrency(-amount, inzoi.EB1TransactionReason.ExpenseDefault)
	end)
	if ok and paid ~= false then
		return true
	end
	print("[BlueCollar] AddCurrency charge failed: " .. tostring(paid))
	local mapOk, map = pcall(function()
		return currency:GetCurrencyMap()
	end)
	if not mapOk or type(map) ~= "table" then
		return false
	end
	for id, value in pairs(map) do
		print(string.format("[BlueCollar] Currency %s = %s", tostring(id), tostring(value)))
		if type(value) == "number" and value >= amount then
			local setOk, setResult = pcall(function()
				return currency:SetCurrency(tostring(id), value - amount, inzoi.EB1TransactionReason.ExpenseDefault)
			end)
			if setOk and setResult ~= false then
				return true
			end
			print("[BlueCollar] SetCurrency failed: " .. tostring(setResult))
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Career state
---------------------------------------------------------------------------

local function worker(entityId)
	local key = tostring(entityId)
	local record = Store.workers[key]
	if record == nil then
		record = {
			id = entityId,
			study = { plumbing = 0, electrical = 0 },
			certified = { plumbing = false, electrical = false },
			marketing = "none",
			chargeDay = -1,
			charged = 0,
			callsToday = 0,
			nextCallAt = nil,
			jobsDone = 0,
		}
		Store.workers[key] = record
	end
	if record.marketing == nil then
		record.marketing = record.takingCalls and "minimal" or "none"
	end
	record.charged = record.charged or 0
	record.callsToday = record.callsToday or 0
	record.chargeDay = record.chargeDay or -1
	return record
end

local function syncFlags(record)
	local id = record.id
	local plumbingReady = record.study.plumbing >= CONFIG.studySessionsNeeded and not record.certified.plumbing
	local electricalReady = record.study.electrical >= CONFIG.studySessionsNeeded and not record.certified.electrical
	setBuff(id, FLAG.plumbingReady, plumbingReady)
	setBuff(id, FLAG.plumbingCertified, record.certified.plumbing)
	setBuff(id, FLAG.electricalReady, electricalReady)
	setBuff(id, FLAG.electricalCertified, record.certified.electrical)
	setBuff(id, "BC_Buff_MarketingHeavy", record.marketing == "heavy")
	setBuff(id, "BC_Buff_MarketingModerate", record.marketing == "moderate")
	setBuff(id, "BC_Buff_MarketingMinimal", record.marketing == "minimal")
end

local function syncAllFlags()
	for _, record in pairs(Store.workers) do
		syncFlags(record)
	end
end

local function scheduleNextCall(record, now, range)
	record.nextCallAt = (now or nowMinutes() or 0) + randomBetween(range)
end

local function tradeName(trade)
	return trade == "plumbing" and "plumbing" or "electrical"
end

local function onStudyFinished(entityId, trade)
	local record = worker(entityId)
	if record.certified[trade] then
		return
	end
	record.study[trade] = math.min(record.study[trade] + 1, CONFIG.studySessionsNeeded)
	if record.study[trade] < CONFIG.studySessionsNeeded then
		local title = (tradeName(trade):gsub("^%l", string.upper))
		notify(string.format("%s study session done (%d of %d).", title, record.study[trade], CONFIG.studySessionsNeeded), entityId)
	elseif skillLevel(entityId, "Housework") >= 3 then
		notify("You are ready to sit the " .. tradeName(trade) .. " exam. Use Obtain Certificate on a computer.", entityId)
	else
		notify("Study complete. Reach Housework level 3 to sit the " .. tradeName(trade) .. " exam.", entityId)
	end
	syncFlags(record)
end

local function onExamFinished(entityId, trade)
	local record = worker(entityId)
	if record.certified[trade] or record.study[trade] < CONFIG.studySessionsNeeded then
		return
	end
	record.certified[trade] = true
	if trade == "plumbing" then
		notify("You passed the plumbing exam. Use Set Marketing Budget on a computer to start getting calls.", entityId)
	else
		notify("You passed the electrical exam. Electrical call-outs are coming in a future update.", entityId)
	end
	syncFlags(record)
end

---------------------------------------------------------------------------
-- Clients and offers
---------------------------------------------------------------------------

local function isAdult(member)
	local group = tostring(member.age_group or "")
	for _, word in ipairs(CHILD_AGE_WORDS) do
		if group:find(word, 1, true) then
			return false
		end
	end
	return true
end

local function shuffle(list)
	for position = #list, 2, -1 do
		local swap = math.random(position)
		list[position], list[swap] = list[swap], list[position]
	end
	return list
end

local function siteHasRepair(siteId, repairBag)
	local sites = manager("FB2SiteManager")
	if sites == nil then
		return nil
	end
	local ok, result = pcall(function()
		return sites:FindSiteBySiteId(siteId):HasObjectFromInteractionBagId(repairBag)
	end)
	if ok and type(result) == "boolean" then
		return result
	end
	return nil
end

local function pickClient(workerId)
	local workerCharacter = findCharacter(workerId)
	local workerHousehold = nil
	if workerCharacter ~= nil then
		local ok, household = pcall(function()
			return workerCharacter:GetHouseholdEntityId()
		end)
		if ok then
			workerHousehold = idValue(household)
		end
	end
	local ok, data = cli("household.list limit=200")
	if not ok or type(data) ~= "table" then
		return nil
	end
	local households = {}
	for _, household in ipairs(toList(data.households)) do
		if household.household_id ~= workerHousehold and (household.member_count or 0) > 0 and (household.residence_site_id or 0) ~= 0 then
			households[#households + 1] = household
		end
	end
	for _, household in ipairs(shuffle(households)) do
		local found, members = cli("household.get_members household_id=" .. household.household_id)
		if found and type(members) == "table" then
			local adults = {}
			for _, member in ipairs(toList(members.members)) do
				if isAdult(member) then
					adults[#adults + 1] = member
				end
			end
			if #adults > 0 then
				local member = adults[math.random(#adults)]
				local character = findCharacter(member.entity_id)
				local siteId = nil
				if character ~= nil then
					local hasHome, home = pcall(function()
						return character:GetHomeSiteId(false)
					end)
					if hasHome and home ~= nil then
						siteId = tostring(home)
					end
				end
				if siteId ~= nil and siteId ~= "" and siteId ~= "None" then
					local name = string.format("%s %s", member.first_name or "", member.last_name or "")
					name = name:match("^%s*(.-)%s*$")
					return {
						id = member.entity_id,
						name = name ~= "" and name or "A client",
						siteId = siteId,
						siteName = household.residence_site_name or "their home",
					}
				end
			end
		end
	end
	return nil
end

local function bookedVisits()
	local visits = {}
	if Store.job ~= nil then
		visits[#visits + 1] = Store.job
	end
	if Store.upcoming ~= nil then
		visits[#visits + 1] = Store.upcoming
	end
	return visits
end

local function visitOverlaps(start, finish)
	for _, visit in ipairs(bookedVisits()) do
		if start < visit.finish and finish > visit.start then
			return true
		end
	end
	return false
end

-- Earliest start today that still has 30 minutes of notice and room for some repair.
local function pickWork(now, siteId)
	local today = math.floor(now / 1440) * 1440
	local available = {}
	local unknown = false
	for _, key in ipairs(FIXTURE_ORDER) do
		local present = siteHasRepair(siteId, FIXTURES[key].repair)
		if present == nil then
			unknown = true
		elseif present then
			available[#available + 1] = key
		end
	end
	if #available == 0 and unknown then
		available = FIXTURE_ORDER
	end
	if #available == 0 then
		return nil
	end
	for _, slot in ipairs(SLOTS) do
		local start = today + slot.hour * 60
		if start - now >= CONFIG.minLeadMinutes then
			local fitting = {}
			for _, key in ipairs(available) do
				local finish = start + FIXTURES[key].hours * 60
				if not visitOverlaps(start, finish) then
					fitting[#fitting + 1] = key
				end
			end
			if #fitting > 0 then
				return { slot = slot, start = start }, fitting[math.random(#fitting)]
			end
		end
	end
	return nil
end

local function quotePay(entityId, fixture)
	local housework = skillLevel(entityId, "Housework")
	local scale = 0.45 + 0.055 * housework
	if scale > 1.15 then
		scale = 1.15
	end
	return math.floor(fixture.basePay * scale)
end

local function tierOf(record)
	return TIERS[record.marketing] or TIERS.none
end

local function dayIndex(now)
	return math.floor(now / 1440)
end

local function businessOpen(now)
	local minute = now % 1440
	return minute >= CONFIG.callsOpenMinute and minute < CONFIG.callsCloseMinute
end

local function scheduleAfterCall(record, now)
	local tier = tierOf(record)
	if record.callsToday >= tier.maxCalls or tier.gap == nil then
		record.nextCallAt = nil
		return
	end
	scheduleNextCall(record, now, tier.gap)
end

-- Charges the unpaid part of today's budget. A cheaper change does not refund the difference.
local function ensurePaid(record, now)
	local today = dayIndex(now)
	if record.chargeDay ~= today then
		record.chargeDay = today
		record.charged = 0
		record.callsToday = 0
		if record.marketing ~= "none" and record.nextCallAt == nil then
			scheduleNextCall(record, now, CONFIG.firstCallDelay)
		end
	end
	local due = tierOf(record).cost - record.charged
	if due <= 0 then
		return true
	end
	if not chargeHousehold(record.id, due) then
		return false
	end
	record.charged = tierOf(record).cost
	notify(string.format("Marketing bill paid: §%d.", record.charged), record.id)
	return true
end

local TIER_NOTICE = {
	heavy = "Heavy marketing is on. Up to five call-outs a day, §100 each morning.",
	moderate = "Moderate marketing is on. About two call-outs a day, §50 each morning.",
	minimal = "Minimal marketing is on. About one call-out a day, §30 each morning.",
}

local function onMarketingChosen(entityId, tier)
	local record = worker(entityId)
	if tier ~= "none" and not (record.certified.plumbing or record.certified.electrical) then
		return
	end
	local previous = record.marketing
	record.marketing = tier
	if tier == "none" then
		record.nextCallAt = nil
		notify("Marketing is off. Call-outs will stop.", entityId)
	else
		local now = nowMinutes() or 0
		if businessOpen(now) and not ensurePaid(record, now) then
			record.marketing = previous
			if previous == "none" then
				record.nextCallAt = nil
			end
			notify("The household cannot afford that marketing budget.", entityId)
		else
			if record.nextCallAt == nil then
				scheduleNextCall(record, now, CONFIG.firstCallDelay)
			end
			notify(TIER_NOTICE[tier], entityId)
		end
	end
	syncFlags(record)
end

local function ringClient(workerId, offer)
	local calls = manager("FB2MobileCallManager")
	local caller = findCharacter(offer.client.id)
	local receiver = findCharacter(workerId)
	if calls == nil or caller == nil or receiver == nil then
		return false
	end
	local ok, problem = pcall(function()
		calls:RequestOutgoingCall(caller:GetEntityId(), receiver:GetEntityId(), offer.callId)
	end)
	if not ok then
		print("[BlueCollar] Could not place the client call: " .. tostring(problem))
	end
	return ok
end

local function tryMakeOffer(record, now)
	local tier = tierOf(record)
	if tier.maxCalls <= 0 or not record.certified.plumbing or Store.offer ~= nil or Store.upcoming ~= nil then
		return
	end
	if not businessOpen(now) then
		return
	end
	if record.callsToday >= tier.maxCalls then
		return
	end
	if record.nextCallAt == nil then
		scheduleNextCall(record, now, CONFIG.firstCallDelay)
		return
	end
	if now < record.nextCallAt then
		return
	end
	local client = pickClient(record.id)
	local slot, fixtureKey = nil, nil
	if client ~= nil then
		slot, fixtureKey = pickWork(now, client.siteId)
	end
	if client == nil then
		record.nextCallAt = now + 30
		return
	end
	if slot == nil or fixtureKey == nil then
		local morning = (dayIndex(now) + 1) * 1440 + CONFIG.callsOpenMinute
		if now % 1440 < CONFIG.callsOpenMinute then
			morning = dayIndex(now) * 1440 + CONFIG.callsOpenMinute
		end
		record.nextCallAt = morning
		return
	end
	local fixture = FIXTURES[fixtureKey]
	local offer = {
		worker = record.id,
		client = client,
		fixture = fixtureKey,
		start = slot.start,
		finish = slot.start + fixture.hours * 60,
		pay = quotePay(record.id, fixture),
		callId = string.format("BC_Call_Plumbing_%s_%s", fixtureKey, slot.slot.id),
		expires = now + CONFIG.missedCallMinutes,
	}
	if not ringClient(record.id, offer) then
		scheduleAfterCall(record, now)
		return
	end
	record.callsToday = record.callsToday + 1
	scheduleAfterCall(record, now)
	Store.offer = offer
	notify(string.format("%s is calling about their %s. They want you there %s and will pay §%d.",
		client.name, fixture.label, slot.slot.spoken, offer.pay), record.id)
end

---------------------------------------------------------------------------
-- Jobs
---------------------------------------------------------------------------

local function endJob(message, pay)
	local job = Store.job
	if job == nil then
		return
	end
	if pay ~= nil and pay > 0 then
		payHousehold(job.worker, pay)
	end
	Store.job = Store.upcoming
	Store.upcoming = nil
	local record = worker(job.worker)
	scheduleAfterCall(record, nowMinutes())
	notify(message, job.worker)
end

local function onOfferAccepted(entityId)
	local offer = Store.offer
	if offer == nil or offer.worker ~= entityId then
		return
	end
	Store.offer = nil
	local booked = {
		worker = offer.worker,
		client = offer.client,
		fixture = offer.fixture,
		start = offer.start,
		finish = offer.finish,
		pay = offer.pay,
		arrived = false,
		fixtureId = nil,
	}
	if Store.job == nil then
		Store.job = booked
	else
		Store.upcoming = booked
	end
	local fixture = FIXTURES[offer.fixture]
	notify(string.format("Booked: %s repair at %s, %s. It is on your calendar. You have %d hours once you arrive.",
		fixture.label, offer.client.siteName, clockText(offer.start, nowMinutes()), fixture.hours), entityId)
end

local function onOfferDeclined(entityId)
	local offer = Store.offer
	if offer == nil or offer.worker ~= entityId then
		return
	end
	Store.offer = nil
	scheduleAfterCall(worker(entityId), nowMinutes())
end

local function siteObjects(siteId)
	local sites = manager("FB2SiteManager")
	if sites == nil then
		return {}
	end
	local ok, ids = pcall(function()
		return sites:FindSiteBySiteId(siteId):GetObjects()
	end)
	if ok then
		return toList(ids)
	end
	return {}
end

local function breakFixture(job)
	local entities = manager("FB2EntityManager")
	if entities == nil then
		return nil
	end
	local tags = { FIXTURES[job.fixture].tag }
	for _, key in ipairs(FIXTURE_ORDER) do
		if key ~= job.fixture then
			tags[#tags + 1] = FIXTURES[key].tag
		end
	end
	local objects = siteObjects(job.client.siteId)
	for _, tag in ipairs(tags) do
		local matches = {}
		for _, objectId in ipairs(objects) do
			local ok, object = pcall(function()
				return entities:FindGameObject(objectId)
			end)
			if ok and object ~= nil then
				local tagged, hasTag = pcall(function()
					return object:HasObjectTag(tag)
				end)
				if tagged and hasTag then
					matches[#matches + 1] = object
				end
			end
		end
		if #matches > 0 then
			local object = matches[math.random(#matches)]
			local ok, problem = pcall(function()
				object:GetComponent(inzoi.EB2ComponentType.State):ChangeState("Broken", "Broken")
			end)
			if ok then
				return idValue(object:GetEntityId())
			end
			print("[BlueCollar] Could not break the fixture: " .. tostring(problem))
		end
	end
	return nil
end

local function locatedSite(entityId)
	local character = findCharacter(entityId)
	if character == nil then
		return nil
	end
	local ok, siteId = pcall(function()
		return character:GetLocatedSiteDtId()
	end)
	if ok and siteId ~= nil then
		return tostring(siteId)
	end
	return nil
end

local function onArrived(now)
	local job = Store.job
	if job == nil or job.arrived then
		return
	end
	job.arrived = true
	job.fixtureId = breakFixture(job)
	if locatedSite(job.client.id) ~= job.client.siteId then
		notify(string.format("Text from %s: I'm out, but I left the door unlocked for you.", job.client.name), job.worker)
	end
	if job.fixtureId == nil then
		local fee = math.floor(job.pay * CONFIG.callOutFeeRatio)
		endJob(string.format("You could not find anything wrong. %s paid a call-out fee of §%d.", job.client.name, fee), fee)
		return
	end
	notify(string.format("The %s is leaking. Repair it before %s to get paid.", FIXTURES[job.fixture].label, clockText(job.finish, now)), job.worker)
end

local function onRepairFinished(entityId, targetId, bagId, now)
	local job = Store.job
	if job == nil or not job.arrived or targetId ~= job.fixtureId then
		return
	end
	if entityId ~= job.worker then
		local fee = math.floor(job.pay * CONFIG.callOutFeeRatio)
		endJob(string.format("%s's household fixed it themselves and paid you a call-out fee of §%d.", job.client.name, fee), fee)
		return
	end
	if now > job.finish then
		return
	end
	worker(entityId).jobsDone = (worker(entityId).jobsDone or 0) + 1
	endJob(string.format("Job done. %s paid you §%d.", job.client.name, job.pay), job.pay)
end

local function checkJob(now)
	local job = Store.job
	if job == nil then
		return
	end
	if not job.arrived and now >= job.start - CONFIG.earlyArrivalMinutes and now <= job.finish then
		if locatedSite(job.worker) == job.client.siteId then
			onArrived(now)
			return
		end
	end
	if now > job.finish then
		if job.arrived then
			endJob(string.format("You ran out of time on the %s. %s will hire someone else.", FIXTURES[job.fixture].label, job.client.name), 0)
		else
			endJob(string.format("You missed your appointment with %s.", job.client.name), 0)
		end
	end
end

local function checkOffer(now)
	local offer = Store.offer
	if offer ~= nil and now > offer.expires then
		Store.offer = nil
		scheduleAfterCall(worker(offer.worker), now)
	end
end

---------------------------------------------------------------------------
-- Event handlers
---------------------------------------------------------------------------

local function onInteractionFinished(payload)
	local entityId = tonumber(payload.entity_id)
	local bagId = tostring(payload.interaction_bag_id or "")
	if entityId == nil then
		return
	end
	if STUDY_BAGS[bagId] then
		onStudyFinished(entityId, STUDY_BAGS[bagId])
	elseif EXAM_BAGS[bagId] then
		onExamFinished(entityId, EXAM_BAGS[bagId])
	elseif bagId:find("Repair", 1, true) then
		onRepairFinished(entityId, tonumber(payload.target_entity_id), bagId, nowMinutes() or 0)
	end
end

local function onBuffAdded(payload)
	local entityId = tonumber(payload.entity_id)
	local buffId = tostring(payload.buff_id or "")
	if entityId == nil then
		return
	end
	if buffId == SIGNAL.accepted then
		setBuff(entityId, buffId, false)
		onOfferAccepted(entityId)
	elseif buffId == SIGNAL.declined then
		setBuff(entityId, buffId, false)
		onOfferDeclined(entityId)
	elseif buffId == SIGNAL.arrived then
		setBuff(entityId, buffId, false)
		if Store.job ~= nil and Store.job.worker == entityId then
			onArrived(nowMinutes() or 0)
		end
	elseif buffId == SIGNAL.visitEnded then
		setBuff(entityId, buffId, false)
		if Store.job ~= nil and Store.job.worker == entityId then
			checkJob(math.max(nowMinutes() or 0, Store.job.finish + 1))
		end
	elseif buffId == "BC_Buff_MarketingOff" then
		setBuff(entityId, buffId, false)
		onMarketingChosen(entityId, "none")
	elseif MARKETING[buffId] ~= nil and worker(entityId).marketing ~= MARKETING[buffId] then
		onMarketingChosen(entityId, MARKETING[buffId])
	end
end

local function onHourChanged()
	syncAllFlags()
end

local function update()
	local now = nowMinutes()
	if now == nil then
		return
	end
	checkOffer(now)
	checkJob(now)
	local possessed = possessedId()
	if possessed ~= nil then
		local record = Store.workers[tostring(possessed)]
		if record == nil then
			return
		end
		record = worker(possessed)
		if record.marketing ~= "none" and businessOpen(now) and not ensurePaid(record, now) then
			record.marketing = "none"
			record.nextCallAt = nil
			notify("The household cannot pay today's marketing bill. Call-outs are off.", possessed)
		end
		tryMakeOffer(record, now)
	end
end

local function subscribe(eventName, handler)
	local handle = inzoi.event.on(eventName, function(payload)
		local ok, problem = pcall(handler, payload or {})
		if not ok then
			print("[BlueCollar] " .. eventName .. " handler failed: " .. tostring(problem))
		end
	end)
	if handle then
		subscriptions[#subscriptions + 1] = { name = eventName, handle = handle }
	else
		print("[BlueCollar] Could not subscribe to " .. eventName)
	end
end

---------------------------------------------------------------------------
-- Lifecycle (bound to the Time manager: one instance for the whole game)
---------------------------------------------------------------------------

---@param self table
---@param owner FB2TimeManager
function M.on_begin(self, owner)
	subscribe("interaction.finished", onInteractionFinished)
	subscribe("buff.added", onBuffAdded)
	subscribe("time.hour_changed", onHourChanged)
	print("[BlueCollar] Controller started")
end

---@param self table
---@param owner FB2TimeManager
---@param dt number
function M.on_tick(self, owner, dt)
	elapsed = elapsed + (dt or 0)
	if elapsed < CONFIG.tickSeconds then
		return
	end
	elapsed = 0
	local ok, problem = pcall(update)
	if not ok then
		print("[BlueCollar] Update failed: " .. tostring(problem))
	end
end

---@param self table
---@param owner FB2TimeManager
function M.on_end(self, owner)
	for _, subscription in ipairs(subscriptions) do
		inzoi.event.off(subscription.name, subscription.handle)
	end
	subscriptions = {}
end

---@param self table
function M.on_savegame(self)
	return Store
end

---@param self table
function M.on_loadgame(self, first, second)
	local data = first
	if type(data) ~= "table" or data.workers == nil then
		data = second
	end
	if type(data) == "table" and type(data.workers) == "table" then
		Store = data
		Store.version = Store.version or 1
	end
	pcall(syncAllFlags)
end

return M
