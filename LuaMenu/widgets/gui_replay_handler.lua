--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "Replays window",
		desc      = "Handles local replays.",
		author    = "GoogleFrog",
		date      = "20 October 2016",
		license   = "GNU LGPL, v2.1 or later",
		layer     = -100000,
		enabled   = true  --  loaded by default?
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Local Variables

local PARTIAL_ADD_NUMBER = 50

local replayListWindow
local selectingReplay, pendingReplay

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Utilities

local function StartReplay(replayPath, engineName, gameName, mapName)
	local offEngine = not WG.Chobby.Configuration:IsValidEngineVersion(engineName)
	if offEngine and Spring.OpenMacReplay then
		WG.Chobby.InformationPopup("This replay requires engine " .. engineName .. ". This build includes " .. Spring.Utilities.GetEngineVersion() .. ".")
		return
	end
	WG.SteamCoopHandler.AttemptGameStart("replay", gameName, mapName, nil, nil, replayPath, offEngine and engineName)
end

local function OpenReplay()
	if selectingReplay or pendingReplay then return end
	if not WG.WrapperLoopback then
		WG.Chobby.InformationPopup("The Zero-K helper is unavailable. Restart Zero-K to import a replay.")
		return
	end
	selectingReplay = true
	Spring.OpenMacReplay()
	local function Poll()
		local result, path = Spring.PollMacReplay()
		if not result then
			WG.Delay(Poll, 0.1)
			return
		end
		selectingReplay = false
		if result == "cancel" then return end
		if result ~= "ok" then
			WG.Chobby.InformationPopup(result == "invalid" and "This file isn’t a valid Zero-K replay." or "Couldn’t import the replay into the demos folder.")
			return
		end
		pendingReplay = path
		WG.WrapperLoopback.ReadReplayInfo(path)
		WG.Delay(function()
			if pendingReplay == path then
				pendingReplay = nil
				WG.Chobby.InformationPopup("The Zero-K helper didn’t respond. Try opening the replay again.")
			end
		end, 15)
	end
	WG.Delay(Poll, 0.1)
end

local function CreateReplayEntry(replayPath, engineName, gameName, mapName)
	local Configuration = WG.Chobby.Configuration

	local fileName = string.sub(replayPath, 7)
	if string.sub(fileName, 0, 4) == "hide" then
		return
	end

	fileName = string.gsub(string.gsub(string.gsub(string.gsub(fileName, " BAR105", ""), " BAR", ""), " maintenance", ""), " develop", "")
	fileName = string.gsub(fileName, "%.sdfz", "")

	local t1, t2, t3, t4, t5 = string.match(fileName, "(%d%d%d%d)-?(%d%d)-?(%d%d)_(%d%d)-?(%d%d)")
	local replayTime = ((t1 and t2 and t3 and t4 and t5) and string.format("%s-%s-%s %s:%s", t1, t2, t3, t4, t5)) or fileName

	local replayPanel = Panel:New {
		x = 0,
		y = 0,
		width = "100%",
		resizable = false,
		draggable = false,
		padding = {0, 0, 0, 0},
	}

	local startButton = Button:New {
		x = 3,
		y = 3,
		bottom = 3,
		width = 65,
		caption = i18n("start"),
		classname = "action_button",
		objectOverrideFont = Configuration:GetButtonFont(2),
		OnClick = {
			function()
				if not replayPath then
					return
				end
				StartReplay(replayPath, engineName, gameName, mapName)
			end
		},
		parent = replayPanel,
	}

	local replayDate = Label:New {
		name = "replayDate",
		x = 85,
		y = 15,
		right = 0,
		height = 16,
		valign = 'center',
		objectOverrideFont = Configuration:GetFont(2),
		caption = replayTime,
		parent = replayPanel,
	}
	local replayMap = Label:New {
		name = "replayMap",
		x = 305,
		y = 15,
		right = 0,
		height = 16,
		valign = 'center',
		objectOverrideFont = Configuration:GetFont(2),
		caption = mapName,
		parent = replayPanel,
	}
	local replayVersion = Label:New {
		name = "replayVersion",
		x = 535,
		y = 15,
		width = 400,
		height = 16,
		valign = 'center',
		objectOverrideFont = Configuration:GetFont(2),
		caption = gameName,
		parent = replayPanel,
	}
	--local replayEngine = TextBox:New {
	--	name = "replayEngine",
	--	x = 535,
	--	y = 16,
	--	width = 400,
	--	height = 20,
	--	valign = 'center',
	--	objectOverrideFont = Configuration:GetFont(2),
	--	text = engineName,
	--	parent = replayPanel,
	--}

	return replayPanel, {replayTime, string.lower(mapName), gameName}
end

local function RawReplaySort(a, b)
	local goodFormatA = (string.sub(a, 0, 8) == "demos\2")
	local goodFormatB = (string.sub(b, 0, 8) == "demos\2")
	if goodFormatA ~= goodFormatB then
		return goodFormatA
	end
	local newFormatA = (string.sub(a, 11, 11) == "-")
	local newFormatB = (string.sub(b, 11, 11) == "-")
	if newFormatA ~= newFormatB then
		return newFormatA
	end
	return a > b
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Controls

local function InitializeControls(parentControl)
	local Configuration = WG.Chobby.Configuration

	Label:New {
		x = 15,
		y = 11,
		width = 180,
		height = 30,
		parent = parentControl,
		objectOverrideFont = Configuration:GetFont(3),
		caption = "Replays",
	}

	local loadingPanel = Panel:New {
		classname = "overlay_window",
		x = "20%",
		y = "45%",
		right = "20%",
		bottom = "45%",
		parent = parentControl,
	}

	local loadingLabel = Label:New {
		x = "5%",
		y = "5%",
		width = "90%",
		height = "90%",
		align = "center",
		valign = "center",
		parent = loadingPanel,
		objectOverrideFont = Configuration:GetFont(3),
		caption = "Loading",
	}

	-------------------------
	-- Replay List
	-------------------------

	local listHolder = Control:New {
		x = 12,
		right = 15,
		y = 60,
		bottom = 15,
		parent = parentControl,
		resizable = false,
		draggable = false,
		padding = {0, 0, 0, 0},
	}

	local headings = {
		{name = "Time", x = 88, width = 207},
		{name = "Map", x = 300, width = 225},
		{name = "Version", x = 530, right = 5},
	}

	local replayList = WG.Chobby.SortableList(listHolder, headings, nil, nil, false)

	local PartialAddReplays, moreButton

	local function AddReplays()
		local replays = VFS.DirList("demos")
		table.sort(replays, RawReplaySort)
		Spring.Utilities.TableEcho(replays, "replaysList")

		replayList:Clear()

		local index = 1
		PartialAddReplays = function()
			loadingPanel:SetVisibility(true)
			loadingPanel:BringToFront()
			if WG.WrapperLoopback then
				for i = index, math.min(index + PARTIAL_ADD_NUMBER - 1, #replays) do
					WG.WrapperLoopback.ReadReplayInfo(replays[i])
					index = i + 1
				end
			end
			moreButton:SetVisibility(WG.WrapperLoopback ~= nil and index <= #replays)
			loadingPanel:SetVisibility(false)
		end

		PartialAddReplays()
	end

	-------------------------
	-- Buttons
	-------------------------

	local buttons = {}
	local font = Configuration:GetButtonFont(3)
	local function ReplayButton(caption, action)
		local button = Button:New {
			y = WG.TOP_BUTTON_Y,
			width = math.max(90, math.ceil(font:GetTextWidth(caption)) + 30),
			height = WG.BUTTON_HEIGHT,
			caption = caption,
			objectOverrideFont = font,
			classname = "option_button",
			parent = parentControl,
			OnClick = {action},
		}
		buttons[#buttons + 1] = button
		return button
	end

	ReplayButton(i18n("refresh"), AddReplays)
	if Spring.OpenMacReplay then
		ReplayButton("Open Replay…", OpenReplay)
		ReplayButton("Browse ZkLib", function()
			WG.BrowserHandler.OpenUrl("https://cdn.zklib.nk0.dev/replays/")
		end)
	end
	if WG.BrowserHandler and Configuration.gameConfig.link_replays then
		ReplayButton(i18n("download"), function()
			WG.BrowserHandler.OpenUrl(Configuration.gameConfig.link_replays())
		end)
	end
	moreButton = ReplayButton(i18n("more"), function()
		if PartialAddReplays then PartialAddReplays() end
	end)

	local function LayoutButtons()
		local x, y = 100, WG.TOP_BUTTON_Y
		for _, button in ipairs(buttons) do
			if button.visible then
				if x + button.width > parentControl.width - 15 then
					x, y = 15, y + WG.BUTTON_HEIGHT + 6
				end
				button:SetPos(x, y)
				x = x + button.width + 8
			end
		end
		local top = y + WG.BUTTON_HEIGHT + 11
		listHolder:SetPos(nil, top, nil, math.max(0, parentControl.height - top - 15))
	end
	parentControl.OnResize[#parentControl.OnResize + 1] = LayoutButtons
	moreButton.OnShow[#moreButton.OnShow + 1] = LayoutButtons
	moreButton.OnHide[#moreButton.OnHide + 1] = LayoutButtons
	AddReplays()
	LayoutButtons()

	local externalFunctions = {}

	function externalFunctions.AddReplay(replayPath, engine, game, map, script)
		local control, sortData = CreateReplayEntry(replayPath, engine, game, map)
		if control then
			replayList:AddItem(replayPath, control, sortData)
		end
	end

	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- External Interface

local ReplayHandler = {}

function ReplayHandler.GetControl()

	local window = Control:New {
		name = "replayHandler",
		x = "0%",
		y = "0%",
		width = "100%",
		height = "100%",
		OnParent = {
			function(obj)
				if obj:IsEmpty() then
					replayListWindow = InitializeControls(obj)
				end
			end
		},
	}
	return window
end

function ReplayHandler.ReadReplayInfoDone(path, engine, game, map, script)
	local start = pendingReplay and pendingReplay == path
	if start then pendingReplay = nil end
	if not engine or engine == "" or not game or game == "" or not map or map == "" then
		if start then WG.Chobby.InformationPopup("Couldn’t read this replay’s engine, game or map.") end
		return
	end
	if replayListWindow then replayListWindow.AddReplay(path, engine, game, map, script) end
	if start then StartReplay(path, engine, game, map) end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Widget Interface

local function DelayedInitialize()
	local Configuration = WG.Chobby.Configuration
	battleStartDisplay = Configuration.game_fullscree
end

function widget:Initialize()
	CHOBBY_DIR = LUA_DIRNAME .. "widgets/chobby/"
	VFS.Include(LUA_DIRNAME .. "widgets/chobby/headers/exports.lua", nil, VFS.RAW_FIRST)

	WG.Delay(DelayedInitialize, 1)

	WG.ReplayHandler = ReplayHandler
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
