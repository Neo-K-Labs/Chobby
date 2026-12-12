-- This file is part of Chobby (GPL v2 or later).
-- macOS port changes assisted by OpenAI Codex.
function widget:GetInfo()
	return {name = "macOS Display", desc = "Handles macOS lobby diagnostic requests",
		author = "Zero-K macOS port", license = "GNU GPL v2 or later", enabled = true,
		-- DrawScreen runs in reverse order. Capture after Chili (API layer -1000).
		api = true, layer = -1001}
end

local captureRequested = false
local lastCheck = Spring.GetTimer()
function widget:Update()
	if Platform.osFamily ~= "MacOS" and Platform.osFamily ~= "MacOSX" then return end
	local now = Spring.GetTimer()
	if Spring.DiffTimers(now, lastCheck) < 1 then return end
	lastCheck = now
	if Spring.GetConfigInt("MacDisableAllTelemetry", 0) == 1 then return end
	local configuration = WG.Chobby and WG.Chobby.Configuration
	local exportRequest = io.open("macos-report-configuration", "r")
	if exportRequest then
		exportRequest:close()
		os.remove("macos-report-configuration")
	end
	if configuration and (exportRequest or Spring.GetConfigInt("MacReportConfiguration", 0) == 1) then
		local file = io.open("macos-report-lobby.json.tmp", "w")
		if file then
			file:write(Spring.Utilities.json.encode({settingsMenuValues = configuration.settingsMenuValues, game_settings = configuration.game_settings}))
			file:close()
			os.rename("macos-report-lobby.json.tmp", "macos-report-lobby.json")
		end
	end
	if Spring.GetGameName() ~= "" then return end
	local request = io.open("macos-report-screenshot", "r")
	if request then
		request:close()
		os.remove("macos-report-screenshot")
		captureRequested = true
	end
end

function widget:DrawScreen()
	if not captureRequested then return end
	captureRequested = false
	if Spring.GetConfigInt("MacDisableAllTelemetry", 0) == 1 or Spring.GetGameName() ~= "" then return end
	local width, height = gl.GetViewSizes()
	Spring.CreateDir("screenshots")
	gl.SaveImage(0, 0, width, height, "screenshots/macos-report-lobby.png")
end
