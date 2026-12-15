--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
function widget:GetInfo()
	return {
		name      = "Download Handler",
		desc      = "Handles downloads",
		author    = "GoogleFrog",
		date      = "10 April 2017",
		license   = "GPL-v2",
		layer     = 0,
		handler   = true,
		api       = true,
		enabled   = true,
	}
end

local externalFunctions = {}
local listeners = {}
local wrapperFunctions = {}

local downloadQueue = {} -- {name, fileType, priority, id}
local downloadCount = 0
local topPriority = 0
local removedDownloads = {}

local requestUpdate = false
local mapCacheDirty = true
local lastRoomMap
local lastDownloadedMap
local lastStreamMaps
local lastCacheLimit
local lastCacheAge
local lastCacheTrim

local USE_WRAPPER_DOWNLOAD = true

-- Wrapper types are RAPID, MAP, MISSION, DEMO, ENGINE, NOTKNOWN
local typeMap = {
	game = "RAPID",
	map = "MAP",
	demo = "DEMO",
}
local reverseTypeMap = {
	RAPID = "game",
	MAP = "map",
	DEMO = "demo",
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Listeners

local function CallListeners(event, ...)
	if listeners[event] == nil then
		return nil -- no event listeners
	end
	local eventListeners = Spring.Utilities.ShallowCopy(listeners[event])
	for i = 1, #eventListeners do
		local listener = eventListeners[i]
		args = {...}
		xpcall(function() listener(listener, unpack(args)) end,
			function(err) Spring.Echo("Campaign Listener Error", err) end )
	end
	return true
end

function externalFunctions.AddListener(event, listener)
	if listener == nil then
		Spring.Log(LOG_SECTION, LOG.ERROR, "Event: " .. tostring(event) .. ", listener cannot be nil")
		return
	end
	local eventListeners = listeners[event]
	if eventListeners == nil then
		eventListeners = {}
		listeners[event] = eventListeners
	end
	table.insert(eventListeners, listener)
end

function externalFunctions.RemoveListener(event, listener)
	if listeners[event] then
		for k, v in pairs(listeners[event]) do
			if v == listener then
				table.remove(listeners[event], k)
				if #listeners[event] == 0 then
					listeners[event] = nil
				end
				break
			end
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Utilities

local function DownloadSortFunc(a, b)
	return a.priority > b.priority or (a.priority == b.priority and a.id < b.id)
end

local function StartDownload(id, name, fileType, battleID)
	if USE_WRAPPER_DOWNLOAD and WG.WrapperLoopback and WG.WrapperLoopback.DownloadFile then
		WG.WrapperLoopback.DownloadFile(name, typeMap[fileType], battleID)
		CallListeners("DownloadStarted", id, name, fileType)
	else
		VFS.DownloadArchive(name, fileType)
	end
end

local function DownloadQueueUpdate()
	requestUpdate = false

	if #downloadQueue == 0 then
		CallListeners("DownloadQueueUpdate", downloadQueue, removedDownloads)
		return
	end
	table.sort(downloadQueue, DownloadSortFunc)

	local front = downloadQueue[1]
	if not front.active then
		StartDownload(front.id, front.name, front.fileType, front.battleID)
		front.active = true
	end

	CallListeners("DownloadQueueUpdate", downloadQueue, removedDownloads)
end

local function GetDownloadIndex(downloadList, name, fileType)
	for i = 1, #downloadList do
		local data = downloadList[i]
		if data.name == name and (data.fileType == fileType or fileType == "map") then
			return i
		end
	end
	return nil
end

local function GetDownloadBySpringDownloadID(downloadList, springDownloadID)
	for i = 1, #downloadList do
		local data = downloadList[i]
		if data.springDownloadID == springDownloadID then
			return i
		end
	end
	return nil
end

local function GetDownloadIndexByName(downloadList, downloadName)
	for i = 1, #downloadList do
		local data = downloadList[i]
		if data.name == downloadName then
			return i
		end
	end
	return nil
end

local function AssociatedSpringDownloadID(springDownloadID, name, fileType)
	local index = GetDownloadIndex(downloadQueue, name, fileType)
	if not index then
		return false
	end
	downloadQueue[index].springDownloadID = springDownloadID
end

local function RetryDownload(name, fileType)
	local index = GetDownloadIndex(downloadQueue, name, fileType)
	if not (index and downloadQueue[index]) then
		return false
	end
	local download = downloadQueue[index]
	download.attempts = (download.attempts or 0) + 1
	if download.attempts >= (WG.Chobby.Configuration.downloadRetryCount or 0) and (Spring.MacOffline or not WG.BattleRoomWindow.IsCurrentMap(name)) then
		return false
	end

	StartDownload(download.id, download.name, download.fileType, download.battleID)
	download.active = true
	return true
end

local function RemoveDownload(name, fileType, putInRemoveList, removalType, fromFastCDN)
	local index = GetDownloadIndex(downloadQueue, name, fileType)
	if not index then
		return false
	end

	fileType = downloadQueue[index].fileType or fileType

	if removalType == "success" then
		if fileType == "map" then
			lastDownloadedMap = name
			mapCacheDirty = true
		end
		CallListeners("DownloadFinished", downloadQueue[index].id, name, fileType)
	else
		CallListeners("DownloadFailed", downloadQueue[index].id, removalType, name, fileType)
	end

	if putInRemoveList then
		downloadQueue[index].removalType = removalType
		downloadQueue[index].fromFastCDN = removalType == "success" and fromFastCDN
		removedDownloads[#removedDownloads + 1] = downloadQueue[index]
	end
	downloadQueue[index] = downloadQueue[#downloadQueue]
	downloadQueue[#downloadQueue] = nil
	requestUpdate = true
	return true
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Externals Functions

function externalFunctions.HasReplay(name)
	local replays = VFS.DirList("demos") -- Please improve on this method.
	if not (string.find(name, "demos/") or string.find(name, "demos\\")) then
		name = "demos/" .. name
	end
	local windowsName = name:gsub('/', '\\')
	for i = 1, #replays do
		if replays[i] == name or replays[i] == windowsName then
			return true
		end
	end
	return false
end

function externalFunctions.QueueDownload(name, fileType, priority, battleID)
	priority = priority or 1
	if priority == -1 then
		priority = topPriority + 1
	end

	if topPriority < priority then
		topPriority = priority
	end

	local index = GetDownloadIndex(downloadQueue, name, fileType)
	if index then
		local data = downloadQueue[index]
		data.battleID = data.battleID or battleID
		if priority > data.priority then
			data.priority = priority
			requestUpdate = true
		end
		return
	end

	downloadCount = downloadCount + 1
	downloadQueue[#downloadQueue + 1] = {
		name = name,
		fileType = fileType,
		battleID = battleID,
		priority = priority,
		id = downloadCount,
	}
	requestUpdate = true
	CallListeners("DownloadQueued", downloadCount, name, fileType)
end

function externalFunctions.SetDownloadTopPriority(name, fileType)
	local index = GetDownloadIndex(downloadQueue, name, fileType)
	if not index then
		return
	end

	topPriority = topPriority + 1
	downloadQueue[index].priority = topPriority
	requestUpdate = true
	return true
end

function externalFunctions.CancelDownload(name, fileType)
	local index = GetDownloadIndex(downloadQueue, name, fileType)
	if not index then
		return false
	end

	if downloadQueue[index].active then
		if USE_WRAPPER_DOWNLOAD and WG.WrapperLoopback and WG.WrapperLoopback.AbortDownload then
			WG.WrapperLoopback.AbortDownload(name, typeMap[fileType])
		end
		return
	end

	downloadQueue[index].removalType = "cancel"
	removedDownloads[#removedDownloads + 1] = downloadQueue[index]

	downloadQueue[index] = downloadQueue[#downloadQueue]
	downloadQueue[#downloadQueue] = nil
	requestUpdate = true
end

function externalFunctions.RetryDownload(name, fileType)
	local index = GetDownloadIndex(removedDownloads, name, fileType)
	if not index then
		return false
	end

	local download = removedDownloads[index]
	externalFunctions.QueueDownload(name, fileType, download.priority, download.battleID)
	removedDownloads[index] = removedDownloads[#removedDownloads]
	removedDownloads[#removedDownloads] = nil
	requestUpdate = true
	return true
end

function externalFunctions.RemoveRemovedDownload(name, fileType)
	local index = GetDownloadIndex(removedDownloads, name, fileType)
	if not index then
		return false
	end

	removedDownloads[index] = removedDownloads[#removedDownloads]
	removedDownloads[#removedDownloads] = nil
	requestUpdate = true
	return true
end

function externalFunctions.MaybeDownloadArchive(name, archiveType, priority, battleID)
	if not VFS.HasArchive(name) then
		externalFunctions.QueueDownload(name, archiveType, priority, battleID)
	end
end

function externalFunctions.GetDownloadQueue()
	return downloadQueue, removedDownloads
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Wrapper Interface

function wrapperFunctions.DownloadFinished(name, fileType, success, aborted, fromFastCDN, elapsed, bytes)
	fileType = fileType and reverseTypeMap[fileType]
	if fileType then
		if not VFS.HasArchive(name) then
			VFS.ScanAllDirs() -- Find downloaded file (if it exists).
		end
		local possiblyRetry = not success and not aborted
		if not (possiblyRetry and RetryDownload(name, fileType)) then
			if possiblyRetry and fileType == "game" then
				WG.WrapperLoopback.DownloadFile(name, typeMap["map"])
			else
				if (not aborted) and (not success) and VFS.HasArchive(name) then
					success = true
				end
				local index = GetDownloadIndex(downloadQueue, name, fileType)
				if index then
					local download = downloadQueue[index]
					download.elapsed = tonumber(elapsed)
					download.transferredBytes = tonumber(bytes)
				end
				RemoveDownload(name, fileType, true, (aborted and "cancel") or (success and "success") or "fail", fromFastCDN)
			end
		end
	end

	--Chotify:Post({
	--	title = "Download " .. ((success and "Finished") or "Failed"),
	--	body = (name or "???") .. " of type " .. (fileType or "???"),
	--})
end

function wrapperFunctions.DownloadFileProgress(name, fileType, progress, secondsRemaining, totalLength, currentSpeed, elapsed)
	local index = GetDownloadIndexByName(downloadQueue, name)
	if not index then
		return
	end

	local download = downloadQueue[index]
	download.elapsed = tonumber(elapsed)
	download.currentSpeed = tonumber(currentSpeed)
	totalLength = math.max(0, tonumber(totalLength) or 0) / 1024^2
	CallListeners("DownloadProgress", download.id, totalLength*math.min(1, (tonumber(progress) or 0)/100), totalLength, name)
end

function wrapperFunctions.ImageDownloadFinished(requestToken, imageUrl, imagePath)
	CallListeners("ImageDownloadFinished", requestToken, imageUrl, imagePath)
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Widget Interface

local function UpdateMacMapCache()
	if not VFS.TrimMacMapCache or not WG.BattleRoomWindow or Spring.GetGameName() ~= "" then
		return
	end
	for i = 1, #downloadQueue do
		if downloadQueue[i].active then return end
	end
	local roomMap = WG.BattleRoomWindow.GetCurrentMap()
	local streamMaps = Spring.GetConfigInt("MacStreamMaps", 0) == 1
	local limit = Spring.GetConfigInt("MacMapCacheMiB", 0)
	local maxAge = Spring.GetConfigInt("MacMapCacheDays", 0)
	local checkAge = maxAge > 0 and not streamMaps
	local ageCheckDue = checkAge and (not lastCacheTrim or Spring.DiffTimers(Spring.GetTimer(), lastCacheTrim) >= 3600)
	if roomMap ~= lastRoomMap then
		lastDownloadedMap = nil
		mapCacheDirty = true
	end
	if mapCacheDirty or streamMaps ~= lastStreamMaps or limit ~= lastCacheLimit or maxAge ~= lastCacheAge or ageCheckDue then
		VFS.TrimMacMapCache(roomMap or (streamMaps and lastDownloadedMap) or "")
		mapCacheDirty = false
		lastRoomMap, lastStreamMaps, lastCacheLimit = roomMap, streamMaps, limit
		lastCacheAge = maxAge
		lastCacheTrim = checkAge and Spring.GetTimer() or nil
	end
end

function widget:Update()
	UpdateMacMapCache()
	if requestUpdate then
		DownloadQueueUpdate()
	end
end

function widget:DownloadProgress(downloadID, downloaded, total)
	local index = GetDownloadBySpringDownloadID(downloadQueue, downloadID)
	if not index then
		return
	end
	local data = downloadQueue[index]
	local now = Spring.GetTimer()
	data.startedAt = data.startedAt or now
	local elapsed = Spring.DiffTimers(now, data.startedAt)
	local delta = elapsed - (data.elapsed or 0)
	if delta > 0 then
		data.currentSpeed = math.max(0, downloaded - (data.downloaded or 0)) / delta
	end
	data.elapsed, data.downloaded, data.total = elapsed, downloaded, total
	CallListeners("DownloadProgress", data.id, downloaded / 1024^2, total / 1024^2, data.name)
end

function widget:DownloadStarted(downloadID)
	local index = GetDownloadBySpringDownloadID(downloadQueue, downloadID)
	if not index then
		return
	end
	local data = downloadQueue[index]
	data.startedAt = Spring.GetTimer()

	CallListeners("DownloadStarted", data.id, data.name, data.fileType)
end

function widget:DownloadFinished(downloadID)
	local index = GetDownloadBySpringDownloadID(downloadQueue, downloadID)
	if not index then
		return
	end
	local data = downloadQueue[index]
	if data.startedAt and data.total and data.total > 0 then
		data.elapsed = Spring.DiffTimers(Spring.GetTimer(), data.startedAt)
		data.transferredBytes = data.total
	end

	RemoveDownload(data.name, data.fileType, true, "success")
end

function widget:DownloadFailed(downloadID, errorID)
	local index = GetDownloadBySpringDownloadID(downloadQueue, downloadID)
	if not index then
		return
	end
	local data = downloadQueue[index]

	RemoveDownload(data.name, data.fileType, true, "fail")
end

function widget:DownloadQueued(downloadID, archiveName, archiveType)
	AssociatedSpringDownloadID(downloadID, archiveName, archiveType)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Initialization


local function TestDownload()
	WG.WrapperLoopback.DownloadFile("Sands of Time v1.0", "MAP")
	Spring.Echo("TestDownload")
	Chotify:Post({
		title = "Download Failed",
		body = "Starting backup download for " .. ("Sands of Time v1.0" or "???"),
	})
end

local function GetRequiredDownloads()
	if Spring.MacOffline or (VFS.TrimMacMapCache and Spring.GetConfigInt("MacStreamMaps", 0) == 1) then
		return
	end
	local Configuration = WG.Chobby.Configuration
	local campaignStartMaps = Configuration.campaignConfig and Configuration.campaignConfig.planetDefs
	if campaignStartMaps then
		campaignStartMaps = campaignStartMaps.startingPlanetMaps or {}
		for i = 1, #campaignStartMaps do
			externalFunctions.MaybeDownloadArchive(campaignStartMaps[i], "map", 1.5)
		end
	end

	local skirmishPages = Configuration.gameConfig and Configuration.gameConfig.skirmishSetupData and Configuration.gameConfig.skirmishSetupData.pages
	if skirmishPages then
		for i = 1, #skirmishPages do
			local pageData = skirmishPages[i]
			if pageData.name == "map" and pageData.options then
				for j = 1, #pageData.options do
					externalFunctions.MaybeDownloadArchive(pageData.options[j], "map", 2)
				end
			end
		end
	end
end

-- Allow for earling listener registration.
WG.DownloadHandler = externalFunctions
function widget:Initialize()
	CHOBBY_DIR = LUA_DIRNAME .. "widgets/chobby/"
	VFS.Include(LUA_DIRNAME .. "widgets/chobby/headers/exports.lua", nil, VFS.RAW_FIRST)

	WG.DownloadWrapperInterface = wrapperFunctions
	WG.Delay(GetRequiredDownloads, 1)
end
