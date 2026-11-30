function widget:GetInfo()
	return {
		name = "ZkMacOS Announcement",
		desc = "Announces ZkMacOS at game start and marks your starting commander",
		author = "Zero-K macOS port (OpenAI Codex assisted)",
		license = "GNU GPL v2 or later",
		layer = 0,
		enabled = true,
	}
end

local started = false
local markerPending = true
local myPlayerID
local markerPosition

local function announcementValue(key, fallback)
	-- Read the launcher's current preferences from the engine's write directory.
	local file = io.open("macos-start-messages.cfg", "r")
	if file then
		for line in file:lines() do
			local value = line:match("^" .. key .. "%s*=%s*(%d+)%s*$")
			if value then
				file:close()
				return tonumber(value)
			end
		end
		file:close()
	end
	return Spring.GetConfigInt(key, fallback)
end

local function announcementText(mapMarker)
	local wording = announcementValue("MacAnnounceWording", 0)
	if wording == 1 then return "Playing on ZkMacOS" end
	if wording == 2 then return "Playing on a laptop" end
	return mapMarker and "Playing on MacOS" or "Playing on macOS"
end

function widget:Initialize()
	if (Platform.osFamily ~= "MacOS" and Platform.osFamily ~= "MacOSX")
		or Spring.IsReplay() or Spring.GetSpectatingState() or Spring.GetGameFrame() > 0 then
		widgetHandler:RemoveWidget(self)
	end
end

function widget:GameStart()
	if started or Spring.IsReplay() or Spring.GetSpectatingState() then
		return
	end
	started = true
	myPlayerID = Spring.GetMyPlayerID()
	if announcementValue("MacAnnounceChat", 0) == 1 then
		Spring.SendCommands("say " .. announcementText(false) .. "; sorry if technical issues disconnect me.")
	end
end

function widget:GameFrame(frame)
	if not started or not markerPending or (frame - 1) % 15 ~= 0 then
		return
	end
	if Spring.GetSpectatingState() then
		widgetHandler:RemoveWidget(self)
		return
	end

	-- Capture the spawn position before the commander starts moving.
	if not markerPosition then
		local teamID = Spring.GetMyTeamID()
		local originalTeamID = Spring.GetPlayerRulesParam(myPlayerID, "commshare_orig_teamid") or teamID
		for _, unitID in ipairs(Spring.GetTeamUnits(teamID) or {}) do
			local def = UnitDefs[Spring.GetUnitDefID(unitID)]
			local params = def and def.customParams
			local ownerTeam = Spring.GetUnitRulesParam(unitID, "commander_owner_team")
			if params and (params.level or params.dynamic_comm)
				and (ownerTeam == originalTeamID or (ownerTeam == nil and originalTeamID == teamID)) then
				local x, _, z = Spring.GetUnitPosition(unitID)
				if x then
					markerPosition = {x, Spring.GetGroundHeight(x, z), z}
					break
				end
			end
		end
	end

	-- Zero-K erases commander start markers on frame 4. Allow that networked
	-- cleanup to finish before placing our ordinary, persistent map marker.
	if markerPosition and frame >= 30 then
		if announcementValue("MacAnnounceMarker", 1) == 1 then
			Spring.MarkerAddPoint(markerPosition[1], markerPosition[2], markerPosition[3], announcementText(true), false)
		end
		markerPending = false
		widgetHandler:RemoveWidget(self)
	end
end
