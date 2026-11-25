local M = {}

local HOME = '"DC_PC_Use_Condition", "TargetNotBusinessType", "Check_NotClubDutyAtSchool"'
local STUDY_CATEGORY = "InteractionBag_DisplayInfo_Computer_Use_Certificate_Study_DisplayCategoryTextId"

local function patch(query, method, value)
	local command = "data.patch method=" .. method .. " query=" .. query .. " value='" .. value .. "'"
	local ok, message = inzoi.cli.execute(command)
	print("[BlueCollar]", query, ok and "ok" or "failed", message or "")
	return ok
end

local function computerAction(id, label, animation)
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
		"GroupID": "Group_Skill_Logic",
		"PostureGroupId": "StandGroup",
		"InteractionBagCategory": "None",
		"StrongEmotionFilters": [],
		"EnqueueConditionIds": [],
		"InteractionVisibleConditionIds": []] .. HOME .. [[],
		"InteractionEnableConditionIds": []] .. HOME .. [[],
		"AutonomyTimeRanges": [],
		"AgingConditionFlags": 504,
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
			"InteractionInfos": [{"InteractionId": "]] .. animation .. [[", "Label": "C", "SuccessNextLabel": "None", "FailNextLabel": "None", "bIsOptional": false}],
			"CoopId": "None",
			"bIsTalk": false,
			"NextInteractionBagId": "None"
		}],
		"DisplayInfo": {
			"DisplayCategoryTextId": "]] .. STUDY_CATEGORY .. [[",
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

local function answer(listKey, label, scriptId)
	local scripts = "[]"
	if scriptId ~= nil then
		scripts = '["' .. scriptId .. '"]'
	end
	return [[{
		"ListKey": "]] .. listKey .. [[",
		"TitleStrId": "]] .. label .. [[",
		"ResultStrId": "]] .. label .. [[",
		"AnswerStrId": "]] .. label .. [[",
		"ConditionId": "None",
		"FinishScriptIds": ]] .. scripts .. [[,
		"Ratio": 1,
		"ColorId": "None"
	}]]
end

function M.on_begin(self)
	local actions = {
		{ id = "BlueCollar_StudyPlumbing", label = "Study for plumbing certification", animation = "Computer_Use_Certificate_Study" },
		{ id = "BlueCollar_StudyElectrical", label = "Study for electrical certification", animation = "Computer_Use_Certificate_Study" },
		{ id = "BlueCollar_TakePlumbingCalls", label = "Take plumbing calls", animation = "Computer_Use" },
	}
	for _, action in ipairs(actions) do
		patch("InteractionBag_Computer", "Append", computerAction(action.id, action.label, action.animation))
	end

	patch("ScheduleInfo", "Append", [[{
		"Id": "BlueCollar_PlumbingVisit",
		"Comment": "Blue Collar",
		"Icon": "None",
		"TitleText": "Plumbing job",
		"DescText": "Repair a fixture at a client's property",
		"OverideScheduleImage": "None",
		"bIsNeedConvertTitleText": false,
		"bIsNeedConvertDescText": false
	}]])

	patch("Script_ChoiceCard", "Append", [[{
		"Id": "BlueCollar_AcceptPlumbing",
		"Comment": "Blue Collar",
		"Scripts": [{
			"IfType": "If",
			"Conditions": [],
			"Executes": [{
				"BaseObject": "Self",
				"Command": "CreateSiteEvent",
				"S1": "BlueCollar_PlumbingVisit",
				"S2": "DaysFromNow",
				"F1": 0,
				"F2": 10,
				"Prob": 1
			}]
		}]
	}]])

	patch("ChoiceCard", "Append", [[{
		"Id": "BlueCollar_PlumbingOfferCard",
		"Comment": "Blue Collar",
		"ChoiceCardType": "Common",
		"DefaultSelect": "Negative",
		"TitleStrId": "Plumbing request",
		"MessageStrId": "A client needs a plumber. Accept the visit?",
		"ConditionId": "None",
		"AudioId": "None",
		"ColorId": "None",
		"PositiveAnswerStrId": "Accept",
		"PositiveAnswerConditionId": "None",
		"NegativeAnswerConditionId": "None",
		"NegativeTitleStrId": "Decline",
		"PositiveChoiceCardAnswers": []] .. answer("1", "Accept", "BlueCollar_AcceptPlumbing") .. [[],
		"NegativeChoiceCardAnswers": []] .. answer("1", "Decline", nil) .. [[]
	}]])

	patch("ChoiceCardGroup", "Append", [[{
		"Id": "BlueCollar_PlumbingOffer",
		"Comment": "Blue Collar",
		"ChoiceCards": [{"ChoiceCardId": "BlueCollar_PlumbingOfferCard", "Ratio": 1}]
	}]])

	patch("SocialEventTemplate", "Append", [[{
		"Id": "BlueCollar_PlumbingVisit",
		"Comment": "Blue Collar",
		"EventType": "SocialEvent",
		"EventCategory": "BlueCollar",
		"DurationHour": 2,
		"ScheduleInfoId": "BlueCollar_PlumbingVisit",
		"IsFixedOverrideTimeline": false,
		"bAutoGrantDoorPrivilege": true,
		"bHideUI": false,
		"IsRepeatable": false,
		"SocialEventType": "Normal",
		"AutoScenarioPlayMinute": -1,
		"FailConditionId": "None",
		"GuideMainTextId": "Repair the leaking fixture",
		"GuideSubTextId": "Finish before the visit ends",
		"PresetObjectCategory": "None",
		"ArrivedRoomPurposeId": "None",
		"bGhostAvailable": false,
		"DisableAutonomyDuringScenario": false,
		"LoadingScreenUIType": "None",
		"RepeatReminderMessageId": "None",
		"RepeatDisbandMessageId": "None",
		"Moods": [],
		"RecommendSiteInfos": [],
		"DisplayInfo": {
			"NameTextId": "Plumbing job",
			"DescTextId": "Repair a fixture",
			"Icon": "None",
			"Thumbnail": "None"
		},
		"RoleInfos": [
			{
				"ListKey": "Worker",
				"RoleId": "BlueCollar_Worker",
				"NameTextId": "Plumber",
				"RoleDescTextId": "",
				"bShowRoleName": true,
				"PickType": "RelatedOnly",
				"RequiredRole": true,
				"IsFixedRole": true,
				"MinRoleNum": 1,
				"MaxRoleNum": 1,
				"PickNum": 1,
				"IsHostRole": true,
				"IsPossessCharacterRole": true,
				"ArrivedInteractionBagId": "None",
				"RoleConditionId": "None",
				"CreateScriptInfos": [],
				"ArrivedScriptInfos": [],
				"StartScriptInfos": [],
				"CancelScriptInfos": [],
				"FinishScriptInfos": []
			},
			{
				"ListKey": "Client",
				"RoleId": "BlueCollar_Client",
				"NameTextId": "Client",
				"RoleDescTextId": "",
				"bShowRoleName": true,
				"PickType": "AnyRelationship",
				"RequiredRole": true,
				"IsFixedRole": false,
				"MinRoleNum": 1,
				"MaxRoleNum": 1,
				"PickNum": 1,
				"IsHostRole": false,
				"IsPossessCharacterRole": false,
				"ArrivedInteractionBagId": "None",
				"RoleConditionId": "None",
				"CreateScriptInfos": [],
				"ArrivedScriptInfos": [],
				"StartScriptInfos": [],
				"CancelScriptInfos": [],
				"FinishScriptInfos": []
			}
		],
		"ActionInfos": [{
			"ActionId": "RepairFixture",
			"VisibleConditions": [],
			"InteractionBagId": "Object_SinkBowl01_Repair",
			"bCanPlayAll": false,
			"ActionDelayMinute": 0,
			"InteractionTargetInfo": {"TargetType": "Object", "TargetId": "None", "TargetTag": "None"},
			"EvnetTargetInfo": {"RoleId": "BlueCollar_Worker", "TargetType": "Role", "TargetRoleOption": "Any", "ActionPlayCount": 1, "FinishOption": "AllFinish"}
		}],
		"SpawnObjectInfos": []
	}]])
end

return M
