local M = {}

local CATEGORY = "InteractionBag_DisplayInfo_Computer_Use_Promotion_DisplayCategoryTextId"

local function row(id, label)
	return [[{
		"Id": "]] .. id .. [[",
		"Comment": "Blue Collar",
		"InteractionRewards": [{"StatId": "None", "Reward": 0, "Tier": "Invalid"}],
		"PreferenceRewards": [],
		"InteractionBagTags": ["ComputerUse"],
		"AddOnAnimId": "None",
		"TPOTags": [],
		"CustomTPOPlanTag": "None",
		"AutonomyGroupTag": "None",
		"GroupID": "Group_HHB",
		"PostureGroupId": "StandGroup",
		"InteractionBagCategory": "None",
		"StrongEmotionFilters": [],
		"EnqueueConditionIds": [],
		"InteractionVisibleConditionIds": ["DC_PC_Use_Condition", "Check_Residence_or_HouseholdBiz", "Check_HHB_HasHouseholdBiz", "Check_NotClubDutyAtSchool"],
		"InteractionEnableConditionIds": ["DC_PC_Use_Condition", "Check_HHB_ComputerSearch", "Check_Residence_or_HouseholdBiz", "Check_NotClubDutyAtSchool"],
		"AutonomyTimeRanges": [],
		"AgingConditionFlags": 480,
		"AutonomyAgingConditionFlags": 0,
		"ZoiGroupFlags": 0,
		"ZoiGroupRotationCoopId": "None",
		"bAddSameInteractionToGroupMember": false,
		"CompetitionRuleId": "None",
		"RepeatCount": 1,
		"InteractionSequence": [{
			"Id": "Use",
			"Probability": 1,
			"bSequencial": false,
			"EnableConditionId": "None",
			"SequenceStartInfos": [],
			"MainInteractionId": "None",
			"InteractionInfos": [{"InteractionId": "Computer_Use_Promotion", "Label": "C", "SuccessNextLabel": "None", "FailNextLabel": "None", "bIsOptional": false}],
			"CoopId": "None",
			"bIsTalk": false,
			"NextInteractionBagId": "None"
		}],
		"DisplayInfo": {
			"DisplayCategoryTextId": "]] .. CATEGORY .. [[",
			"DisplayTextId": "]] .. label .. [[",
			"OverrideQueueTextId": "",
			"Icon": "None",
			"InteractionQueueIcon": "None",
			"PanelIcon": "None",
			"PanelIconId": "None",
			"PanelIconColorId": "None",
			"LeftMarkerId": "None",
			"PanelIconWithBG": {"IconId": "None", "BGColor1Id": "None", "BGColor2Id": "None"},
			"bHideUI": false
		},
		"bRejectable": false,
		"bUniqueInQueue": true,
		"bForFixedDesk": false,
		"bNonCancelable": false,
		"SelectedScriptId": "None",
		"StartScriptIds": [],
		"FinishScriptIds": [],
		"StartHowlingInfos": [],
		"ConsumeCurrencyId": "None",
		"ConsumeCurrencyValue": 0,
		"bIgnoreConsumeCurrencyCheck": false,
		"bGhostAvailable": false,
		"AutonomyCooltimeMin": 1440,
		"bAlwaysExposeToSLM": false,
		"AutonomySLMCooltimeMin": 1440,
		"ActionsPerformedInThePastHourText": "None",
		"ActionHintText": "None",
		"CurrentStateHintText": "None",
		"ActionHintTextForSLM": "]] .. label .. [[",
		"ActionHintTextList": "None"
	}]]
end

local ACTIONS = {
	{ id = "BlueCollar_TakePlumbingCalls", label = "Take plumbing calls" },
	{ id = "BlueCollar_AcceptPlumbingJob", label = "Accept plumbing job" },
	{ id = "BlueCollar_DeclinePlumbingJob", label = "Decline plumbing job" },
}

function M.on_begin(self)
	for _, action in ipairs(ACTIONS) do
		local command = "data.patch method=Append query=InteractionBag_HHB value='" .. row(action.id, action.label) .. "'"
		local ok, message = inzoi.cli.execute(command)
		print("[BlueCollar] menu", action.id, ok and "ok" or "failed", message or "")
	end
end

return M
