--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "Download Window",
		desc      = "Handles download visuals.",
		author    = "GoogleFrog",
		date      = "19 July 2016",
		license   = "GNU LGPL, v2.1 or later",
		layer     = -100000,
		enabled   = true  --  loaded by default?
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Configuration

local ORDER_WIDTH = 74
local NAME_LEFT = ORDER_WIDTH + 8
local STATUS_LEFT, NAME_RIGHT = "42%", "59%"
local SPEED_LEFT, STATUS_RIGHT = "73%", "28%"
local ROW_HEIGHT = 52

local STATUS_PRIORITY = {
	active = 1,
	pending = 2,
	cancelled = 3,
	failed = 4,
	success = 5,
}

local NAME_MAP = {
	active = "",
	connecting = "Connecting...",
	pending = "Queued",
	cancel = "\255\255\255\0Cancelled",
	fail = "\255\255\0\0Failed",
	success = "\255\0\255\0Complete",
}

local BUTTON_MAP = {
	active = {cancel = true},
	connecting = {cancel = true},
	pending = {cancel = true, priority = true},
	cancel = {retry = true},
	fail = {retry = true},
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Local Variables

local downloads = {}
local downloadList

local completedDownloads = 1

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Utilities

local function FormatElapsed(seconds)
	if seconds < 0.1 then
		return "<0.1s"
	end
	if seconds < 60 then
		return string.format("%.1fs", seconds)
	end
	local whole = math.floor(seconds)
	return string.format("%d:%02d", math.floor(whole / 60), whole % 60)
end

local function FormatSpeed(bytesPerSecond)
	if bytesPerSecond >= 1024^2 then
		return string.format("%.1f MiB/s", bytesPerSecond / 1024^2)
	end
	if bytesPerSecond >= 1024 then
		return string.format("%.1f KiB/s", bytesPerSecond / 1024)
	end
	return string.format("%.0f B/s", bytesPerSecond)
end

local function CreateDownloadEntry(downloadData)
	local Configuration = WG.Chobby.Configuration

	local fileName = downloadData.name
	local fileType = downloadData.fileType
	local completionOrder = false

	local sortData = {downloadData.priority - downloadData.id/100000, downloadData.name, 1, 0}

	local progressBar
	local statusPriority = 1

	local holder = Panel:New {
		x = 0,
		y = 0,
		width = "100%",
		resizable = false,
		draggable = false,
		padding = {0, 0, 0, 0},
	}

	local retryButton = Button:New {
		x = 3,
		y = 3,
		bottom = 3,
		width = ORDER_WIDTH - 4,
		caption = i18n("retry"),
		objectOverrideFont = WG.Chobby.Configuration:GetButtonFont(2),
		classname = "action_button",
		OnClick = {
			function ()
				WG.DownloadHandler.RetryDownload(fileName, fileType)
			end
		},
		parent = holder,
	}

	local cancelButton = Button:New {
		x = 3,
		y = 3,
		bottom = 3,
		width = ORDER_WIDTH - 4,
		caption = i18n("cancel"),
		objectOverrideFont = WG.Chobby.Configuration:GetButtonFont(2),
		classname = "negative_button",
		OnClick = {
			function ()
				WG.DownloadHandler.CancelDownload(fileName, fileType)
			end
		},
		parent = holder,
	}

	local priorityButton = Button:New {
		x = 3,
		y = 3,
		bottom = 3,
		width = ORDER_WIDTH - 4,
		caption = i18n("to_front"),
		objectOverrideFont = WG.Chobby.Configuration:GetButtonFont(2),
		classname = "action_button",
		OnClick = {
			function ()
				WG.DownloadHandler.SetDownloadTopPriority(fileName, fileType)
			end
		},
		parent = holder,
	}

	TextBox:New {
		x = NAME_LEFT,
		y = 5,
		right = NAME_RIGHT,
		bottom = 4,
		padding = {4, 0, 6, 0},
		autoHeight = false,
		tooltip = downloadData.name,
		objectOverrideFont = Configuration:GetFont(2),
		text = downloadData.name,
		parent = holder,
	}

	local statusBox = TextBox:New {
		x = STATUS_LEFT,
		y = 5,
		right = STATUS_RIGHT,
		bottom = 4,
		padding = {6, 0, 6, 0},
		autoHeight = false,
		objectOverrideFont = Configuration:GetFont(2),
		text = downloadData.removalType or "pending",
		parent = holder,
	}

	local speedBox = TextBox:New {
		x = SPEED_LEFT,
		y = 5,
		right = 5,
		bottom = 4,
		padding = {6, 0, 0, 0},
		autoHeight = false,
		objectOverrideFont = Configuration:GetFont(2),
		text = "",
		parent = holder,
	}

	local function UpdateStatus()
		local statusString = downloadData.removalType
		if statusString then
			if progressBar then
				progressBar:Dispose()
				progressBar = nil
			end
			if not completionOrder then
				completionOrder = completedDownloads - 1000000
				completedDownloads = completedDownloads + 1
			end
		else
			completionOrder = false
			if downloadData.active and not progressBar then
				statusString = "connecting"
			elseif progressBar then
				statusString = "active"
			else
				statusString = "pending"
			end
		end

		statusPriority = STATUS_PRIORITY[statusString] or 1
		local statusText = NAME_MAP[statusString] or ""
		local speedText = ""
		local speed = 0
		local elapsed = downloadData.elapsed
		if statusString == "success" then
			if downloadData.fromFastCDN then
				statusText = statusText .. " (ZkLib)"
				if elapsed then statusText = statusText .. "\n" .. FormatElapsed(elapsed) end
			end
			if elapsed and elapsed > 0 and downloadData.transferredBytes then
				speed = downloadData.transferredBytes / elapsed
				speedText = FormatSpeed(speed) .. " avg\n" .. FormatElapsed(elapsed)
			end
		elseif not downloadData.removalType and downloadData.active and elapsed then
			speed = downloadData.currentSpeed or 0
			speedText = FormatSpeed(speed) .. "\n" .. FormatElapsed(elapsed)
		end
		statusBox:SetText(statusText)
		speedBox:SetText(speedText)
		sortData[4] = speed

		local buttons = BUTTON_MAP[statusString]

		retryButton:SetVisibility((buttons and buttons.retry) or false)
		priorityButton:SetVisibility((buttons and buttons.priority) or false)
		cancelButton:SetVisibility((buttons and buttons.cancel) or false)
	end

	UpdateStatus()

	local externalFunctions = {}

	function externalFunctions.SetProgress(sizeCurrent, sizeTotal)
		if sizeCurrent <= 0 or sizeTotal <= 0 then
			UpdateStatus()
			return
		end

		if not progressBar then
			progressBar = Progressbar:New {
				x = STATUS_LEFT,
				y = 2,
				right = STATUS_RIGHT,
				bottom = 2,
				value = 0,
				parent = holder,
			}
		end
		progressBar:SetCaption(string.format("%.1f", sizeCurrent) .. "/" .. string.format("%.1f", sizeTotal) .. " MB")
		progressBar:SetValue(100*sizeCurrent/sizeTotal)

		UpdateStatus()
	end

	function externalFunctions.GetHolder()
		return holder
	end

	function externalFunctions.UpdateAndGetSortOrder(newData)
		if not newData then
			return sortData
		end
		downloadData = newData
		UpdateStatus()

		sortData[1] = (completionOrder or downloadData.priority) - downloadData.id/100000
		sortData[3] = statusPriority

		return sortData
	end

	return externalFunctions
end

local function DownloadNumberUpdate(downloadCount)
	local interfaceRoot = WG.Chobby and WG.Chobby.interfaceRoot
	if not interfaceRoot then
		return
	end
	interfaceRoot.GetRightPanelHandler().SetActivity("downloads", downloadCount)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Initialization

local function AddDownloadEntry(data)
	local name = data.name
	downloads[name] = CreateDownloadEntry(data)
	local control = downloads[name].GetHolder()
	if control then
		return {name, control, downloads[name].UpdateAndGetSortOrder()}
	end
end

local function UpdateOrAddDownloadEntry(data)
	local name = data.name
	if downloads[name] then
		downloadList:UpdateItemSorting(name, downloads[name].UpdateAndGetSortOrder(data), true)
	else
		local entry = AddDownloadEntry(data)
		if entry then
			downloadList:AddItem(entry[1], entry[2], entry[3])
		end
	end
end

local function InitializeControls(window)
	Label:New {
		x = 15,
		y = 11,
		width = 180,
		height = 30,
		parent = window,
		objectOverrideFont = WG.Chobby.Configuration:GetFont(3),
		caption = "Downloads",
	}

	-------------------------
	-- Download List
	-------------------------

	local listHolder = Control:New {
		x = 12,
		right = 15,
		y = 52,
		bottom = 15,
		parent = window,
		resizable = false,
		draggable = false,
		padding = {0, 0, 0, 0},
	}

	local headings = {
		{name = "Order", x = 5, width = ORDER_WIDTH},
		{name = "Name", x = NAME_LEFT, right = NAME_RIGHT},
		{name = "Status", x = STATUS_LEFT, right = STATUS_RIGHT},
		{name = "Speed", x = SPEED_LEFT, right = 5},
	}

	downloadList = WG.Chobby.SortableList(listHolder, headings, ROW_HEIGHT, nil, false)

	local function AddCurrentDownloads()
		local queue, finished = WG.DownloadHandler.GetDownloadQueue()

		local items = {}
		for i = 1, #queue do
			local entry = AddDownloadEntry(queue[i])
			if entry then
				items[#items + 1] = entry
			end
		end

		for i = 1, #finished do
			local entry = AddDownloadEntry(finished[i])
			if entry then
				items[#items + 1] = entry
			end
		end

		downloadList:AddItems(items)
	end

	AddCurrentDownloads()
		-------------------------
	-- Buttons
	-------------------------

	Button:New {
		right = 8,
		y = 5,
		width = 165,
		height = 38,
		caption = i18n("rescan_files"),
		objectOverrideFont = WG.Chobby.Configuration:GetButtonFont(3),
		classname = "option_button",
		parent = window,
		OnClick = {
			function ()
				VFS.ScanAllDirs()
			end
		},
	}

	-------------------------
	-- Listeners
	-------------------------

	local function DownloadQueueUpdate(_, queue, finished)
		for i = 1, #queue do
			UpdateOrAddDownloadEntry(queue[i])
		end

		for i = 1, #finished do
			UpdateOrAddDownloadEntry(finished[i])
		end
		downloadList:UpdateOrder(items)
	end

	WG.DownloadHandler.AddListener("DownloadQueueUpdate", DownloadQueueUpdate)

	local function DownloadProgress(_, _, sizeCurrent, sizeTotal, name)
		if downloads[name] then
			downloads[name].SetProgress(sizeCurrent, sizeTotal)
			if downloadList.sortBy == 4 then downloadList:UpdateOrder() end
		end
	end

	WG.DownloadHandler.AddListener("DownloadProgress", DownloadProgress)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- External Interface

local DownloadWindow = {}

local initialized = false
function DownloadWindow.GetControl()
	local window = Control:New {
		x = "0%",
		y = "0%",
		width = "100%",
		height = "100%",
		OnParent = {
			function(obj)
				if not initialized then
					initialized = true
					InitializeControls(obj)
				end
			end
		},
	}

	local function DownloadQueueUpdateAlways(_, queue, finished)
		DownloadNumberUpdate((queue and #queue) or 0)
	end

	WG.DownloadHandler.AddListener("DownloadQueueUpdate", DownloadQueueUpdateAlways)

	return window
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Widget Interface

local function DelayedInitialize()
end

function widget:Initialize()
	CHOBBY_DIR = LUA_DIRNAME .. "widgets/chobby/"
	VFS.Include(LUA_DIRNAME .. "widgets/chobby/headers/exports.lua", nil, VFS.RAW_FIRST)

	WG.Delay(DelayedInitialize, 1)

	WG.DownloadWindow = DownloadWindow
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
