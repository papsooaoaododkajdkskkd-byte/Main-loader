--[[
	NEKO for Roblox  -  Luau LocalScript recreation of the ImGui "neko" menu (neko.cpp)

	Put this LocalScript in StarterPlayer > StarterPlayerScripts (or StarterGui).
	INSERT opens / closes the menu (rebindable in Miscellaneous > Menu).

	Everything follows the C++ source 1:1: window 1061x689, same coordinates, colours,
	pages / rows / texts, spring animations (jelly press, sliding pills, popup unroll,
	staggered intro, collapsible cards, ripple buttons, keybind listening ...).

	ICONS: drawn from the official Lucide SVG files (downloaded once, cached in workspace/neko/icons).
	FONTS (executor): on first run the script downloads Comfortaa (Google Fonts), saves them with writefile to  workspace/neko/fonts/  and loads them with
	getcustomasset. Later runs reuse the saved files. You can also drop the files from the archive into that
	folder yourself, or set WEB.ownBases to your own host. If nothing works it falls back to Nunito + drawn icons.
]]

local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TextService      = game:GetService("TextService")
local HttpService      = game:GetService("HttpService")

local player    = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

--==================================================================================================
-- config / theme
--==================================================================================================
-- Layout: "full" is the desktop layout; "compact" drops the logo / profile cards and shrinks the nav to an icon rail
-- so the window is smaller and fits phones at a readable scale (choose it under Miscellaneous > Menu > Layout).
local L
do
	local mode = 1
	pcall(function()
		if isfile and readfile and isfile("neko/settings.json") then
			local d = HttpService:JSONDecode(readfile("neko/settings.json"))
			if type(d) == "table" and type(d.compact) == "number" then mode = d.compact end
		end
	end)
	local touchOnly = UserInputService.TouchEnabled and not UserInputService.MouseEnabled
	if mode == 2 or (mode == 1 and touchOnly) then
		L = { compact = true, cx0 = 108, cx1 = 837, cy1 = 440, w = 851, h = 452, labels = false,
			nav = { 12, 12, 96, 440 }, navY0 = 64, navStep = 62, navW = 56, navCx = 54, navIconX = 54 }
	else
		L = { compact = false, cx0 = 318, cx1 = 1047, cy1 = 677, w = 1061, h = 689, labels = true,
			nav = { 12, 308, 302, 677 }, navY0 = 351, navStep = 56, navW = 265, navCx = 156.5, navIconX = 56 }
	end
	L.tabX = L.cx0 + 19
	L.sbL = L.cx1 - 219
	L.sbR = L.cx1 - 17
	L.viewH = L.cy1 - 110
end
local WIN_W, WIN_H = L.w, L.h
local ROW_H        = 73

local FONT_SCALE = 1.0
local FONT, httpGet

do
	local ASSET_DIR = "neko/fonts" -- relative to the executor's workspace folder
	local FALLBACK = "rbxasset://fonts/families/Nunito.json"

	-- Where the fonts are downloaded from when they are not already in workspace/neko/fonts.
	local WEB = {
		-- Comfortaa (OFL) from Google Fonts: the css lists one ttf url per weight
		googleCss = "https://fonts.googleapis.com/css2?family=Comfortaa:wght@500;600;700",
		-- Optional: your own host that serves Comfortaa-Medium/SemiBold/Bold.ttf (the files from the archive).
		-- Tried FIRST. Must end with "/", e.g. "https://raw.githubusercontent.com/YOU/REPO/main/neko/fonts/"
		ownBases = {},
	}

	-- GET request that gives up after `timeout` seconds instead of freezing the script
	function httpGet(url, timeout)
		local result, done = nil, false
		task.spawn(function()
			local ok, res = pcall(function()
				local req = (syn and syn.request) or request or http_request or (http and http.request)
				if req then
					local r = req({
						Url = url,
						Method = "GET",
						-- old browser user-agent: Google Fonts then answers with .ttf links instead of woff2
						Headers = { ["User-Agent"] = "Mozilla/5.0 (Linux; U; Android 2.2; en-us) AppleWebKit/533.1" },
					})
					if r and (r.StatusCode == nil or r.StatusCode == 200) then return r.Body end
					return nil
				end
				return game:HttpGet(url)
			end)
			if ok then result = res end
			done = true
		end)
		local t0 = os.clock()
		while not done and os.clock() - t0 < (timeout or 8) do task.wait(0.05) end
		return result
	end

	local function isTtf(body)
		if type(body) ~= "string" or #body < 20000 then return false end
		local m = body:sub(1, 4)
		return m == "\0\1\0\0" or m == "true" or m == "OTTO"
	end

	local function saveTtf(path, urls)
		for _, url in ipairs(urls) do
			local body = httpGet(url, 12)
			if isTtf(body) then
				writefile(path, body)
				return true
			end
		end
		return false
	end

	local function ensureFolders()
		for _, d in ipairs({ "neko", ASSET_DIR }) do
			if isfolder and makefolder and not isfolder(d) then pcall(makefolder, d) end
		end
	end

	local FACES = {
		{ file = "Comfortaa-Medium.ttf",   name = "Medium",   weight = 500 },
		{ file = "Comfortaa-SemiBold.ttf", name = "SemiBold", weight = 600 },
		{ file = "Comfortaa-Bold.ttf",     name = "Bold",     weight = 700 },
	}

	local function download()
		ensureFolders()
		local googleUrls
		for _, f in ipairs(FACES) do
			local path = ASSET_DIR .. "/" .. f.file
			if not isfile(path) then
				if not googleUrls then
					googleUrls = {}
					local css = httpGet(WEB.googleCss, 10)
					if css then
						for block in css:gmatch("@font%-face%s*%b{}") do
							local w = block:match("font%-weight:%s*(%d+)")
							local u = block:match("url%(['\"]?(https?://[^%)'\"]+)")
							if w and u and not googleUrls[w] then googleUrls[w] = u end
						end
					end
				end
				local urls = {}
				for _, b in ipairs(WEB.ownBases) do urls[#urls + 1] = b .. f.file end
				if googleUrls[tostring(f.weight)] then urls[#urls + 1] = googleUrls[tostring(f.weight)] end
				saveTtf(path, urls)
			end
		end
	end

	-- family json from the cached .ttf files -> getcustomasset id (nil when something is missing)
	local function buildFamily()
		local ok, id = pcall(function()
			assert(getcustomasset and writefile and isfile, "no custom asset api")
			local list = {}
			for _, f in ipairs(FACES) do
				local path = ASSET_DIR .. "/" .. f.file
				assert(isfile(path), "missing " .. path)
				list[#list + 1] = { name = f.name, weight = f.weight, style = "normal", assetId = getcustomasset(path) }
			end
			writefile(ASSET_DIR .. "/NekoComfortaa.json", HttpService:JSONEncode({ name = "NekoComfortaa", faces = list }))
			return getcustomasset(ASSET_DIR .. "/NekoComfortaa.json")
		end)
		if ok and id then return id end
		return nil, id
	end

	local function setFamily(family)
		FONT = FONT or {}
		FONT.family = family
		FONT.Medium = Font.new(family, Enum.FontWeight.Medium)
		FONT.Semi   = Font.new(family, Enum.FontWeight.SemiBold)
		FONT.Bold   = Font.new(family, Enum.FontWeight.Bold)
	end

	-- 1) the menu always starts at once with the built-in font (or the cached Comfortaa)
	FONT = {}
	setFamily(FALLBACK)
	FONT.applied = FALLBACK
	local cachedId = buildFamily()
	if cachedId then
		setFamily(cachedId)
		FONT.applied = cachedId
	else
		-- 2) not cached yet: download in the background, the menu swaps to Comfortaa when it is ready
		task.spawn(function()
			local ok, err = pcall(download)
			if not ok then warn("[neko] font download: " .. tostring(err)) end
			local id, why = buildFamily()
			if id then
				setFamily(id) -- picked up by applyFonts() in the main loop
			else
				warn("[neko] Comfortaa not available (" .. tostring(why) .. "), keeping the fallback font")
			end
		end)
	end
end
print("[neko] fonts: " .. (FONT.family == FONT.applied and "ready" or "loading in background"))

local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end

local COL = {
	WindowBg    = rgb(42, 45, 58),
	Panel       = rgb(37, 41, 53),
	Card        = rgb(33, 36, 47),
	TopBorder   = rgb(222, 150, 190),
	Accent      = rgb(228, 146, 192),
	Text        = rgb(226, 229, 238),
	TextDim     = rgb(146, 150, 162),
	NavText     = rgb(192, 196, 214),
	Pill        = rgb(66, 70, 90),
	PillHover   = rgb(58, 62, 82),
	Control     = rgb(64, 66, 80),
	ControlHov  = rgb(72, 74, 90),
	ControlText = rgb(214, 216, 228),
	Separator   = rgb(50, 53, 64),
	RowSep      = rgb(29, 32, 42),
	LogoSep     = rgb(64, 67, 82),
	Knob        = rgb(240, 243, 245),
	PopupBg     = rgb(45, 48, 62),
	SecTitle    = rgb(214, 138, 180),
	SecTitleHov = rgb(240, 168, 208),
}

--==================================================================================================
-- state
--==================================================================================================
local cfg = {
	-- Aiming / Main
	aimEnabled = false, targeting = 1, aimKey = nil, keyMode = 1, sticky = false, aimMode = 1,
	noSleep = false, smoothness = 35, fov = 120, showFov = true, hitPart = 1, prediction = false,
	predAmount = 0.135, teamCheck = true, wallCheck = false, aliveCheck = true,
	-- Aiming / Silent
	silentEnabled = false, silentKey = nil, hitChance = 100, silentPart = 1, silentFov = 90, silentShowFov = false,
	-- Aiming / Triggerbot
	trigEnabled = false, trigKey = nil, trigMode = 1, trigDelay = 40, trigTeam = true,
	-- Visuals / Players
	espEnabled = false, boxes = true, boxStyle = 1, names = true, health = true, tracers = false,
	chams = false, espDist = 1500,
	-- Visuals / World
	fullbright = false, noFog = false, customTime = false, timeOfDay = 14,
	-- Visuals / Crosshair
	xhair = false, xhairStyle = 1, xhairSize = 10, xhairSpin = false,
	-- Misc / Movement
	walkspeed = false, walkAmount = 24, infJump = false, noclip = false, noclipKey = nil,
	-- Misc / Character
	antiAfk = true, autoRespawn = false, fovCamera = 70,
	-- Misc / Menu
	menuKey = "Insert", watermark = true, keybindList = false, uiScale = 2,
	uiSounds = true, accent = { 228, 146, 192 }, accentHue = 322, cfgName = "",
	bgImage = "", bgOpacity = 0.6, iconImage = "", compact = 1, sizeMul = 1, snowAmount = 70,
	snowMode = (os.date("%m") == "12" or os.date("%m") == "01") and 2 or 1,
	-- Cloud
	config = 1, autoload = false, autosave = true,
	-- Games
	gameOverrides = true, gameProfile = 1,
}

local LISTS = {
	Targeting = { "Default", "Closest", "Distance", "Health" },
	KeyModes  = { "Hold", "Toggle", "Always" },
	AimModes  = { "Camera", "Mouse" },
	HitParts  = { "Head", "Torso", "Closest" },
	BoxStyles = { "Full", "Corners", "3D" },
	Xhair     = { "Cross", "Dot", "Circle" },
	Scales    = { "90%", "100%", "110%", "125%" },
	Configs   = { "default" }, -- filled from workspace/neko/configs
	Snow      = { "Off", "Menu", "Screen" },
	Layouts   = { "Auto", "Compact", "Full" },
	Profiles  = { "Auto", "Universal" },
}
local SCALE_VALUES = { 0.9, 1.0, 1.1, 1.25 }

local StatsService = game:GetService("Stats")
local IS_TOUCH = UserInputService.TouchEnabled and not UserInputService.MouseEnabled
local VERSION = "v1.1.0"
local notify -- assigned further down (toast)
local setOpen -- assigned further down (menu open / close)
local playSound, useAccent, setAccentColor, syncAccent, watchAccent

do
	local SoundService = game:GetService("SoundService")

	-- small ui sounds (silent when the file does not exist or UI Sounds is off)
	function playSound(id, vol, speed)
		if not cfg.uiSounds then return end
		pcall(function()
			local snd = Instance.new("Sound")
			snd.SoundId = id
			snd.Volume = vol or 0.2
			snd.PlaybackSpeed = speed or 1
			snd.Parent = SoundService
			snd:Play()
			task.delay(2, function() snd:Destroy() end)
		end)
	end

	-- accent colour: everything with a fixed accent colour registers here and is recoloured live
	local accentBinds, appliedAccent, lastHue = {}, nil, cfg.accentHue
	function useAccent(inst, prop, kind)
		accentBinds[#accentBinds + 1] = { inst, prop, kind or "accent" }
		return inst
	end
	local function applyAccent()
		local a = cfg.accent
		if type(a) ~= "table" or #a < 3 then return end
		local key = a[1] .. "," .. a[2] .. "," .. a[3]
		if key == appliedAccent then return end
		appliedAccent = key
		local c = Color3.fromRGB(a[1], a[2], a[3])
		COL.Accent = c
		COL.TopBorder = c:Lerp(Color3.new(0, 0, 0), 0.03)
		COL.SecTitle = c:Lerp(Color3.new(0, 0, 0), 0.06)
		COL.SecTitleHov = c:Lerp(Color3.new(1, 1, 1), 0.2)
		for i = #accentBinds, 1, -1 do
			local b = accentBinds[i]
			if b[1]:IsDescendantOf(game) then
				b[1][b[2]] = (b[3] == "border" and COL.TopBorder) or (b[3] == "title" and COL.SecTitle) or COL.Accent
			else
				table.remove(accentBinds, i)
			end
		end
	end
	function setAccentColor(t)
		cfg.accent = { t[1], t[2], t[3] }
		cfg.accentHue = math.floor(Color3.fromRGB(t[1], t[2], t[3]):ToHSV() * 360 + 0.5)
		lastHue = cfg.accentHue
	end
	function syncAccent() lastHue = cfg.accentHue end
	function watchAccent()
		if cfg.accentHue ~= lastHue then
			lastHue = cfg.accentHue
			local c = Color3.fromHSV(cfg.accentHue / 360, 0.36, 0.89)
			cfg.accent = { math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5) }
		end
		applyAccent()
	end
end

-- tooltips: setTip(guiObject, text, priority); shown after hovering ~0.45 s (see updateTip)
local tips = {}
local function setTip(obj, text, prio)
	tips[#tips + 1] = { obj = obj, text = text, prio = prio or 1 }
end

local NAV_NAMES = { "Aiming", "Visuals", "Miscellaneous", "Cloud", "Games" }
local SUBTABS = {
	{ "Main", "Silent", "Triggerbot" },
	{ "Players", "World", "Crosshair" },
	{ "Movement", "Character", "Menu" },
	{ "Configs", "Scripts" },
	{ "Supported", "Settings" },
}

-- row specs:  {"toggle", title, desc, key} {"combo", title, desc, key, list, width}
--             {"key", title, desc, key}    {"slider", title, desc, key, min, max, fmt}
--             {"button", title, desc, label, action}
local PAGES = {
	[1] = {
		[1] = {
			{ title = "Main", rows = {
				{ "toggle", "Enabled", "Masterswitch for the aimbot", "aimEnabled" },
				{ "combo", "Targeting Mode", "How the aimbot selects targets", "targeting", "Targeting", 180 },
				{ "key", "Aimbot Key", "Activates the aimbot", "aimKey" },
				{ "combo", "Key Mode", "How the aimbot key behaves", "keyMode", "KeyModes", 143 },
				{ "toggle", "Sticky", "Locks onto the current target until it dies", "sticky" },
				{ "combo", "Aim Mode", "How the aimbot moves your aim", "aimMode", "AimModes", 143 },
				{ "toggle", "No Sleep", "Runs the aimbot at full speed with no delays for maximum precision", "noSleep" },
			} },
			{ title = "Smoothing", rows = {
				{ "slider", "Smoothness", "Higher values move your aim more gently", "smoothness", 0, 100, "%.0f%%" },
				{ "slider", "Field of View", "Radius around the crosshair to search", "fov", 10, 500, "%.0f" },
				{ "toggle", "Show FOV", "Draws the field of view circle", "showFov" },
			} },
			{ title = "Targeting", rows = {
				{ "combo", "Hit Part", "Which body part to aim at", "hitPart", "HitParts", 143 },
				{ "toggle", "Prediction", "Leads moving targets", "prediction" },
				{ "slider", "Prediction Amount", "How far ahead to lead targets", "predAmount", 0, 0.5, "%.3f" },
				{ "toggle", "Team Check", "Ignores players on your team", "teamCheck" },
				{ "toggle", "Wall Check", "Ignores targets behind walls", "wallCheck" },
				{ "toggle", "Alive Check", "Ignores knocked or dead players", "aliveCheck" },
			} },
		},
		[2] = {
			{ title = "Silent", rows = {
				{ "toggle", "Enabled", "Masterswitch for silent aim", "silentEnabled" },
				{ "key", "Silent Key", "Activates silent aim", "silentKey" },
				{ "slider", "Hit Chance", "Chance for a shot to be redirected", "hitChance", 0, 100, "%.0f%%" },
				{ "combo", "Hit Part", "Which body part to redirect to", "silentPart", "HitParts", 143 },
				{ "slider", "Field of View", "Radius around the crosshair to search", "silentFov", 10, 500, "%.0f" },
				{ "toggle", "Show FOV", "Draws the field of view circle", "silentShowFov" },
			} },
		},
		[3] = {
			{ title = "Triggerbot", rows = {
				{ "toggle", "Enabled", "Masterswitch for the triggerbot", "trigEnabled" },
				{ "key", "Trigger Key", "Activates the triggerbot", "trigKey" },
				{ "combo", "Key Mode", "How the trigger key behaves", "trigMode", "KeyModes", 143 },
				{ "slider", "Delay", "Milliseconds to wait before shooting", "trigDelay", 0, 300, "%.0f ms" },
				{ "toggle", "Team Check", "Ignores players on your team", "trigTeam" },
			} },
		},
	},
	[2] = {
		[1] = {
			{ title = "Players", rows = {
				{ "toggle", "Enabled", "Masterswitch for player visuals", "espEnabled" },
				{ "toggle", "Boxes", "Draws a box around players", "boxes" },
				{ "combo", "Box Style", "How boxes are drawn", "boxStyle", "BoxStyles", 143 },
				{ "toggle", "Names", "Shows player names", "names" },
				{ "toggle", "Health Bars", "Shows player health", "health" },
				{ "toggle", "Tracers", "Draws lines to players", "tracers" },
				{ "toggle", "Chams", "Highlights players through walls", "chams" },
				{ "slider", "Max Distance", "Hides players further than this", "espDist", 100, 5000, "%.0f" },
			} },
		},
		[2] = {
			{ title = "World", rows = {
				{ "toggle", "Fullbright", "Lights up the whole map", "fullbright" },
				{ "toggle", "No Fog", "Removes distance fog", "noFog" },
				{ "toggle", "Custom Time", "Overrides the time of day", "customTime" },
				{ "slider", "Time of Day", "Clock time used when overriding", "timeOfDay", 0, 24, "%.1f h" },
			} },
		},
		[3] = {
			{ title = "Crosshair", rows = {
				{ "toggle", "Enabled", "Draws a custom crosshair", "xhair" },
				{ "combo", "Style", "Shape of the crosshair", "xhairStyle", "Xhair", 143 },
				{ "slider", "Size", "Crosshair size in pixels", "xhairSize", 2, 40, "%.0f px" },
				{ "toggle", "Spin", "Slowly rotates the crosshair", "xhairSpin" },
			} },
		},
	},
	[3] = {
		[1] = {
			{ title = "Movement", rows = {
				{ "toggle", "Walkspeed", "Overrides your walk speed", "walkspeed" },
				{ "slider", "Speed", "Walk speed while enabled", "walkAmount", 16, 100, "%.0f" },
				{ "toggle", "Infinite Jump", "Jump again while in the air", "infJump" },
				{ "toggle", "Noclip", "Walk through walls", "noclip" },
				{ "key", "Noclip Key", "Toggles noclip", "noclipKey" },
			} },
		},
		[2] = {
			{ title = "Character", rows = {
				{ "toggle", "Anti AFK", "Prevents being kicked for idling", "antiAfk" },
				{ "toggle", "Auto Respawn", "Respawns instantly after dying", "autoRespawn" },
				{ "slider", "Camera FOV", "Your camera's field of view", "fovCamera", 50, 120, "%.0f" },
			} },
		},
		[3] = {
			{ title = "Menu", rows = {
				{ "key", "Menu Key", "Opens and closes this menu", "menuKey" },
				{ "toggle", "Watermark", "Shows the neko watermark", "watermark" },
				{ "toggle", "Keybind List", "Shows active keybinds on screen", "keybindList" },
				{ "combo", "UI Scale", "Size of the menu", "uiScale", "Scales", 143 },
				{ "slider", "Window Size", "Or drag the bottom-right corner of the menu", "sizeMul", 0.5, 1.6, "%.2f" },
				{ "combo", "Layout", "Compact layout for phones (applies after re-running the script)", "compact", "Layouts", 143 },
			} },
			{ title = "Appearance", rows = {
				{ "color", "Accent Color", "Recolors the whole menu", "accent" },
				{ "slider", "Accent Hue", "Fine tune the accent colour", "accentHue", 0, 360, "%.0f" },
				{ "input", "Background Image", "Roblox image id, or a png in your workspace folder", "bgImage", "Image id" },
				{ "slider", "Background Opacity", "How strongly the background shows", "bgOpacity", 0, 1, "%.2f" },
				{ "input", "Icon Image", "Image id for the floating icon and pop-ups", "iconImage", "Image id" },
				{ "combo", "Snowfall", "Falling snow inside the menu or over the whole screen", "snowMode", "Snow", 143 },
				{ "slider", "Snow Amount", "How many flakes fall", "snowAmount", 10, 140, "%.0f" },
			} },
			{ title = "System", rows = {
				{ "toggle", "UI Sounds", "Plays small click sounds", "uiSounds" },
				{ "button", "Reset Position", "Moves the menu and the icon back to their default spot", "Reset", "resetpos" },
				{ "button", "Unload", "Removes neko from the game", "Unload", "unload" },
			} },
		},
	},
	[4] = {
		[1] = {
			{ title = "Configs", rows = {
				{ "combo", "Config", "The config to load or save", "config", "Configs", 180 },
				{ "button", "Load", "Applies the selected config", "Load", "load" },
				{ "button", "Save", "Overwrites the selected config", "Save", "save" },
				{ "input", "New Config", "Type a name and press Enter to create it", "cfgName", "Config name", "create" },
				{ "button", "Delete", "Removes the selected config file", "Delete", "delete" },
				{ "button", "Refresh", "Rescans the config folder", "Refresh", "refresh" },
				{ "toggle", "Autoload", "Loads the selected config on inject", "autoload" },
				{ "toggle", "Autosave", "Saves changes automatically", "autosave" },
			} },
		},
		[2] = {
			{ title = "Scripts", rows = {
				{ "button", "Browse", "Community scripts shared through the cloud", "Open" },
				{ "button", "Refresh", "Fetches the latest script list", "Refresh" },
			} },
		},
	},
	[5] = {
		[1] = {
			{ title = "Supported", rows = {
				{ "button", "Universal", "Works in every experience", "Active" },
				{ "button", "Arsenal", "Game specific features and checks", "View" },
				{ "button", "Da Hood", "Game specific features and checks", "View" },
				{ "button", "Rivals", "Game specific features and checks", "View" },
			} },
		},
		[2] = {
			{ title = "Settings", rows = {
				{ "toggle", "Game Overrides", "Uses game specific settings when available", "gameOverrides" },
				{ "combo", "Profile", "Which settings profile to use", "gameProfile", "Profiles", 143 },
			} },
			{ title = "About", rows = {
				{ "info", "Version", "Build of the menu you are running", "$version" },
				{ "info", "Player", "The account you are signed in with", "$player" },
				{ "info", "Executor", "Detected from your environment", "$executor" },
				{ "info", "Game", "The experience you are in", "$game" },
			} },
			{ title = "Changelog", rows = {
				{ "info", "Configs", "Save, load, create and autoload configs", "!NEW" },
				{ "info", "Overlays", "Watermark with fps and ping, keybind list", "!NEW" },
				{ "info", "Accent colours", "Presets plus a hue slider", "!NEW" },
				{ "info", "Typed values", "Click a slider value to type it", "!NEW" },
				{ "info", "Floating icon", "Click to open or close, drag to move", "!NEW" },
			} },
		},
	},
}

local tab, sub = 1, { 1, 1, 1, 1, 1 }
local search = ""
local open = true
local sections = {}
local pageUpdaters = {}
local waiting = nil -- keybind currently listening
local canvasH = 0
local scrollTarget, scrollCur = 0, 0

-- animation clocks
local dt, gTime, pageTime, tabsTime = 0, 0, 0, 0

--==================================================================================================
-- math / springs
--==================================================================================================
local function clamp(x, a, b) return math.max(a, math.min(b, x)) end
local function sat(x) return clamp(x, 0, 1) end
local function lerp(a, b, t) return a + (b - a) * t end
local function easeOutBack(t, s)
	s = s or 1.7
	t = sat(t) - 1
	return 1 + (s + 1) * t * t * t + s * t * t
end

local function newSpring(x0) return { x = x0, v = 0 } end

local function stepSpring(st, target, freq, damping)
	local x, v = st.x, st.v
	local steps = 4
	local h = dt / steps
	for _ = 1, steps do
		local a = freq * freq * (target - x) - 2 * damping * freq * v
		v += a * h
		x += v * h
	end
	if math.abs(target - x) < 1e-4 and math.abs(v) < 1e-3 then x, v = target, 0 end
	st.x, st.v = x, v
	return x, v
end

local function anim(st, target, speed)
	st.x = lerp(st.x, target, sat(dt * (speed or 14)))
	if math.abs(st.x - target) < 0.001 then st.x = target end
	return st.x
end

local function newJelly() return { x = newSpring(1), y = newSpring(1) } end
local function jelly(js, held, hovered, amount)
	amount = amount or 1
	local tx = held and (1 + 0.05 * amount) or (hovered and (1 + 0.018 * amount) or 1)
	local ty = held and (1 - 0.10 * amount) or (hovered and (1 + 0.018 * amount) or 1)
	return stepSpring(js.x, tx, 17, 0.3), stepSpring(js.y, ty, 21, 0.28)
end

--==================================================================================================
-- gui builders
--==================================================================================================
-- every offset is rounded to whole pixels: fractional positions are what makes text blurry
local function UD(x, y)
	return UDim2.fromOffset(math.floor(x + 0.5), math.floor(y + 0.5))
end

-- place a frame by centre + size on whole pixels (no AnchorPoint -> no half pixels)
local function Place(f, cx, cy, w, h)
	w, h = math.max(1, math.floor(w + 0.5)), math.max(1, math.floor(h + 0.5))
	f.AnchorPoint = Vector2.new(0, 0)
	f.Size = UDim2.fromOffset(w, h)
	f.Position = UDim2.fromOffset(math.floor(cx - w / 2 + 0.5), math.floor(cy - h / 2 + 0.5))
end

local function corner(inst, r)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = inst
	return c
end

local function Box(parent, x, y, w, h, color, r)
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	f.BackgroundColor3 = color
	f.Position = UD(x, y)
	f.Size = UD(w, h)
	if r and r > 0 then corner(f, r) end
	f.Parent = parent
	return f
end

-- centred circle (x, y = centre, d = diameter)
local function Circle(parent, cx, cy, d, color)
	local f = Box(parent, cx, cy, d, d, color, 999)
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	return f
end

-- zero-size frame whose children are positioned relative to its centre
local function Center(parent, cx, cy)
	local c = Instance.new("Frame")
	c.BackgroundTransparency = 1
	c.BorderSizePixel = 0
	c.Size = UD(0, 0)
	c.AnchorPoint = Vector2.new(0.5, 0.5)
	c.Position = UD(cx, cy)
	c.Parent = parent
	return c
end

local function Label(parent, text, x, cy, size, color, font, ax)
	ax = ax or 0
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.BorderSizePixel = 0
	l.FontFace = font
	l.TextSize = math.max(1, math.floor(size * FONT_SCALE + 0.5))
	l.Text = text
	l.TextColor3 = color
	local lh = math.ceil(size * 1.4 / 2) * 2
	if ax == 0.5 then
		l.Size = UD(400, lh) -- fixed even width, text centred: edges stay on whole pixels
	else
		l.AutomaticSize = Enum.AutomaticSize.X
		l.Size = UD(0, lh)
	end
	l.AnchorPoint = Vector2.new(ax, 0.5)
	l.Position = UD(x, cy)
	l.TextWrapped = false
	l.TextXAlignment = ax == 0 and Enum.TextXAlignment.Left or (ax == 1 and Enum.TextXAlignment.Right or Enum.TextXAlignment.Center)
	l.TextYAlignment = Enum.TextYAlignment.Center
	l.Parent = parent
	return l
end

local function ClickArea(parent, x, y, w, h)
	local b = Instance.new("TextButton")
	b.Text = ""
	b.AutoButtonColor = false
	b.BackgroundTransparency = 1
	b.BorderSizePixel = 0
	b.Position = UD(x, y)
	b.Size = UD(w, h)
	b.Parent = parent
	return b
end

-- line segment between two points
local function Seg(parent, x1, y1, x2, y2, th, color)
	local dx, dy = x2 - x1, y2 - y1
	local len = math.sqrt(dx * dx + dy * dy)
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	f.BackgroundColor3 = color
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2)
	f.Size = UDim2.fromOffset(len + th * 0.5, th)
	f.Rotation = math.deg(math.atan2(dy, dx))
	corner(f, th / 2)
	f.Parent = parent
	return f
end

local function Poly(parent, pts, th, color)
	local out = {}
	for i = 1, #pts - 1 do
		out[#out + 1] = Seg(parent, pts[i][1], pts[i][2], pts[i + 1][1], pts[i + 1][2], th, color)
	end
	return out
end

local function bezier(p0, p1, p2, p3, n)
	local pts = {}
	for i = 0, n do
		local t = i / n
		local u = 1 - t
		pts[#pts + 1] = {
			u * u * u * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t * t * t * p3[1],
			u * u * u * p0[2] + 3 * u * u * t * p1[2] + 3 * u * t * t * p2[2] + t * t * t * p3[2],
		}
	end
	return pts
end

local function arcPts(cx, cy, r, a0, a1, n)
	local pts = {}
	for i = 0, n do
		local a = lerp(a0, a1, i / n)
		pts[#pts + 1] = { cx + math.cos(a) * r, cy + math.sin(a) * r }
	end
	return pts
end

local function Ring(parent, cx, cy, D, th, color)
	local f = Instance.new("Frame")
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UD(cx, cy)
	local d = math.max(D - th, 1)
	f.Size = UD(d, d)
	corner(f, 999)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = th
	s.Parent = f
	f.Parent = parent
	return s
end

local function paint(list, col)
	for _, o in ipairs(list) do
		if o:IsA("UIStroke") then o.Color = col
		elseif o:IsA("TextLabel") then o.TextColor3 = col
		else o.BackgroundColor3 = col end
	end
end

local bgState = { a = 0, panels = {} } -- a = how much a background image is showing (0..1)

local function Panel(parent, x0, y0, x1, y1, r)
	local f = Box(parent, x0, y0, x1 - x0, y1 - y0, COL.Panel, r)
	bgState.panels[#bgState.panels + 1] = f
	local s = Instance.new("UIStroke")
	s.Color = rgb(40, 43, 56)
	s.Thickness = 3
	s.Transparency = 0.55
	s.Parent = f
	return f
end

-- text measuring (exact, may yield) + a non-yielding per-character estimate for per-frame use
local measureCache, charW = {}, {}
local function px(size) return math.max(1, math.floor(size * FONT_SCALE + 0.5)) end

local function measure(text, size, fname)
	local k = fname .. size .. text
	local c = measureCache[k]
	if c then return c end
	local p = Instance.new("GetTextBoundsParams")
	p.Text = text
	p.Font = FONT[fname]
	p.Size = px(size)
	p.Width = 10000
	-- GetTextBoundsAsync can stall while a custom font is still loading: wait only briefly for it
	local got
	if not measureCache["\0off"] then
		task.spawn(function()
			local ok, v = pcall(function() return TextService:GetTextBoundsAsync(p) end)
			if ok and v then got = v.X end
		end)
	end
	local t0 = os.clock()
	if measureCache["\0off"] then
		got = nil -- text measuring is not answering on this device: use estimates only
	else
		while got == nil and os.clock() - t0 < 0.4 do task.wait() end
		if got == nil then
			measureCache["\0miss"] = (measureCache["\0miss"] or 0) + 1
			if measureCache["\0miss"] >= 2 then measureCache["\0off"] = true end
		end
	end
	local w = got or (#text * size * 0.55)
	measureCache[k] = w
	return w
end

local function preloadChars(chars, size, fname)
	for i = 1, #chars do
		local ch = chars:sub(i, i)
		charW[fname .. size .. ch] = measure(ch, size, fname)
	end
end

local function fastMeasure(text, size, fname)
	local w = 0
	for i = 1, #text do
		w += charW[fname .. size .. text:sub(i, i)] or size * 0.55
	end
	return w
end

-- input helpers
local function mouseOver(f)
	local m = UserInputService:GetMouseLocation()
	local p, s = f.AbsolutePosition, f.AbsoluteSize
	return m.X >= p.X and m.X <= p.X + s.X and m.Y >= p.Y and m.Y <= p.Y + s.Y
end

local function bind(btn)
	local s = { hover = false, held = false, input = nil }
	btn.MouseEnter:Connect(function() s.hover = true end)
	btn.MouseLeave:Connect(function() s.hover = false end)
	btn.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			s.held = true
			s.input = i
		end
	end)
	function s.poll()
		if s.held then
			local i = s.input
			if i and i.UserInputType == Enum.UserInputType.Touch then
				if i.UserInputState == Enum.UserInputState.End or i.UserInputState == Enum.UserInputState.Cancel then s.held = false end
			elseif not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
				s.held = false
			end
		end
		return s.hover, s.held
	end
	function s.x()
		local i = s.input
		if i and i.UserInputType == Enum.UserInputType.Touch then return i.Position.X end
		return UserInputService:GetMouseLocation().X
	end
	return s
end

local function Chevron(parent, cx, cy, s, th, color)
	local c = Center(parent, cx, cy)
	local len = s * 1.118 + th * 0.4
	local ang = math.deg(math.atan2(0.5, 1))
	local function bar(px_, rot)
		local f = Box(c, px_, 0, len, th, color, th / 2)
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Rotation = rot
		return f
	end
	local parts = { bar(-s / 2, -ang), bar(s / 2, ang), Circle(c, 0, -s / 2, th, color) }
	return { frame = c, paint = function(col) paint(parts, col) end }
end

--==================================================================================================
-- icons (drawn from shapes, replacing lucide.ttf)
--==================================================================================================
-- Lucide icons from the official SVG files ---------------------------------------------------------
local SvgIcon
do
local SVG_BASES = {
	"https://unpkg.com/lucide-static@0.525.0/icons/",
	"https://cdn.jsdelivr.net/npm/lucide-static@0.525.0/icons/",
}
local ICON_DIR = "neko/icons"

local function svgNums(str)
	local out, i = {}, 1
	while true do
		local s, e = str:find("^[%s,]*[-+]?%d*%.?%d+", i)
		if not s then break end
		out[#out + 1] = tonumber((str:sub(s, e):gsub("[%s,]", "")))
		i = e + 1
	end
	return out
end

-- SVG elliptical arc -> points (endpoint to centre parameterisation)
local function svgArc(x1, y1, rx, ry, phi, fa, fs, x2, y2, add)
	if (x1 == x2 and y1 == y2) or rx == 0 or ry == 0 then add(x2, y2) return end
	rx, ry = math.abs(rx), math.abs(ry)
	local cosp, sinp = math.cos(math.rad(phi)), math.sin(math.rad(phi))
	local dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
	local x1p = cosp * dx + sinp * dy
	local y1p = -sinp * dx + cosp * dy
	local lam = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
	if lam > 1 then
		local sq = math.sqrt(lam)
		rx, ry = rx * sq, ry * sq
	end
	local num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
	local den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
	local co = math.sqrt(math.max(0, num / den))
	if fa == fs then co = -co end
	local cxp = co * rx * y1p / ry
	local cyp = -co * ry * x1p / rx
	local cx = cosp * cxp - sinp * cyp + (x1 + x2) / 2
	local cy = sinp * cxp + cosp * cyp + (y1 + y2) / 2
	local t1 = math.atan2((y1p - cyp) / ry, (x1p - cxp) / rx)
	local t2 = math.atan2((-y1p - cyp) / ry, (-x1p - cxp) / rx)
	local dth = t2 - t1
	if not fs and dth > 0 then dth -= math.pi * 2 elseif fs and dth < 0 then dth += math.pi * 2 end
	local n = math.max(2, math.ceil(math.abs(dth) / (math.pi / 12)))
	for k = 1, n do
		local t = t1 + dth * k / n
		add(cosp * rx * math.cos(t) - sinp * ry * math.sin(t) + cx, sinp * rx * math.cos(t) + cosp * ry * math.sin(t) + cy)
	end
end

local function svgFlatten(d)
	local polys, cur = {}, nil
	local x, y, sx, sy = 0, 0, 0, 0
	local lcx, lcy, lastC = 0, 0, false
	local function add(nx, ny) cur[#cur + 1] = { nx, ny } x, y = nx, ny end
	local function start(nx, ny) cur = { { nx, ny } } polys[#polys + 1] = cur x, y, sx, sy = nx, ny, nx, ny end
	for cmd, args in d:gmatch("([MmLlHhVvCcSsQqZzAa])([^MmLlHhVvCcSsQqZzAa]*)") do
		local n = svgNums(args)
		local rel = cmd ~= cmd:upper()
		local c = cmd:upper()
		local i = 1
		local isC = false
		if c == "Z" then
			if cur then add(sx, sy) end
		elseif c == "M" then
			local first = true
			while i + 1 <= #n do
				local nx, ny = n[i], n[i + 1]
				if rel then nx, ny = nx + x, ny + y end
				if first then start(nx, ny) first = false else add(nx, ny) end
				i += 2
			end
		elseif c == "L" then
			while i + 1 <= #n do
				local nx, ny = n[i], n[i + 1]
				if rel then nx, ny = nx + x, ny + y end
				add(nx, ny)
				i += 2
			end
		elseif c == "H" then
			while i <= #n do add(rel and x + n[i] or n[i], y) i += 1 end
		elseif c == "V" then
			while i <= #n do add(x, rel and y + n[i] or n[i]) i += 1 end
		elseif c == "C" or c == "S" then
			isC = true
			local step = c == "C" and 6 or 4
			while i + step - 1 <= #n do
				local ox, oy = rel and x or 0, rel and y or 0
				local x1, y1, x2, y2, ex, ey
				if c == "C" then
					x1, y1, x2, y2, ex, ey = n[i] + ox, n[i + 1] + oy, n[i + 2] + ox, n[i + 3] + oy, n[i + 4] + ox, n[i + 5] + oy
				else
					if lastC then x1, y1 = 2 * x - lcx, 2 * y - lcy else x1, y1 = x, y end
					x2, y2, ex, ey = n[i] + ox, n[i + 1] + oy, n[i + 2] + ox, n[i + 3] + oy
				end
				local pts = bezier({ x, y }, { x1, y1 }, { x2, y2 }, { ex, ey }, 8)
				for k = 2, #pts do add(pts[k][1], pts[k][2]) end
				lcx, lcy, lastC = x2, y2, true
				i += step
			end
		elseif c == "Q" then
			while i + 3 <= #n do
				local ox, oy = rel and x or 0, rel and y or 0
				local qx, qy, ex, ey = n[i] + ox, n[i + 1] + oy, n[i + 2] + ox, n[i + 3] + oy
				local pts = bezier({ x, y }, { x + (qx - x) * 2 / 3, y + (qy - y) * 2 / 3 },
					{ ex + (qx - ex) * 2 / 3, ey + (qy - ey) * 2 / 3 }, { ex, ey }, 8)
				for k = 2, #pts do add(pts[k][1], pts[k][2]) end
				i += 4
			end
		elseif c == "A" then
			while i + 6 <= #n do
				local ex, ey = n[i + 5], n[i + 6]
				if rel then ex, ey = ex + x, ey + y end
				svgArc(x, y, n[i], n[i + 1], n[i + 2], n[i + 3] ~= 0, n[i + 4] ~= 0, ex, ey, add)
				i += 7
			end
		end
		lastC = isC
	end
	return polys
end

local function loadSvg(name)
	local path = ICON_DIR .. "/" .. name .. ".svg"
	local ok, text = pcall(function()
		if isfile and readfile and isfile(path) then return readfile(path) end
		return nil -- not cached yet: the background download (see the startup block) fetches it for next time
	end)
	if ok then return text end
	return nil
end

-- Draws a Lucide icon (24x24 grid, stroke 2) as rotated line segments; returns the parts to paint, or nil.
function SvgIcon(root, name, size, bold, col)
	local svg = loadSvg(name)
	if not svg then return nil end
	local lines
	local ok = pcall(function()
		lines = {}
		for tag, attrs in svg:gmatch("<(%a+)([^>]*)>") do
			local function a(nm) return attrs:match("%f[%w]" .. nm .. "=\"([^\"]*)\"") end
			if tag == "path" and a("d") then
				for _, pl in ipairs(svgFlatten(a("d"))) do lines[#lines + 1] = pl end
			elseif tag == "line" then
				lines[#lines + 1] = { { tonumber(a("x1")), tonumber(a("y1")) }, { tonumber(a("x2")), tonumber(a("y2")) } }
			elseif tag == "circle" then
				local cx, cy, r = tonumber(a("cx")), tonumber(a("cy")), tonumber(a("r"))
				local pl = {}
				for i = 0, 28 do
					local t = i / 28 * math.pi * 2
					pl[#pl + 1] = { cx + math.cos(t) * r, cy + math.sin(t) * r }
				end
				lines[#lines + 1] = pl
			elseif tag == "polyline" or tag == "polygon" then
				local nm = svgNums(a("points") or "")
				local pl = {}
				for i = 1, #nm - 1, 2 do pl[#pl + 1] = { nm[i], nm[i + 1] } end
				if tag == "polygon" and #pl > 0 then pl[#pl + 1] = pl[1] end
				lines[#lines + 1] = pl
			end
		end
	end)
	if not ok or #lines == 0 then return nil end
	local k = size / 24
	local th = 2 * k + bold
	local parts = {}
	for _, pl in ipairs(lines) do
		for i = 1, #pl - 1 do
			parts[#parts + 1] = Seg(root, (pl[i][1] - 12) * k, (pl[i][2] - 12) * k, (pl[i + 1][1] - 12) * k, (pl[i + 1][2] - 12) * k, th, col)
		end
	end
	return parts
end

end

local ICONS = {}

function ICONS.locate(root, col, k)
	do
		local P = SvgIcon(root, "locate-fixed", 22, 0.7, col)
		if P then return P end
	end
	local P, th = {}, 2.4 * k
	P[#P + 1] = Ring(root, 0, 0, 14 * k, th, col)
	P[#P + 1] = Ring(root, 0, 0, 6 * k, th, col)
	local function tick(x, y, w, h) P[#P + 1] = Box(root, x - w / 2, y - h / 2, w, h, col, th / 2) end
	tick(-8.5 * k, 0, 3 * k + 0.8, th)
	tick(8.5 * k, 0, 3 * k + 0.8, th)
	tick(0, -8.5 * k, th, 3 * k + 0.8)
	tick(0, 8.5 * k, th, 3 * k + 0.8)
	return P
end

function ICONS.eyeoff(root, col, k)
	do
		local P = SvgIcon(root, "eye-off", 22, 0.7, col)
		if P then return P end
	end
	local P, th = {}, 2.4 * k
	local a, b, N = 10 * k, 6.2 * k, 10
	local top, bot = {}, {}
	for i = 0, N do
		local x = -a + 2 * a * i / N
		local u = x / a
		local y = b * (1 - u * u)
		top[#top + 1] = { x, -y }
		bot[#bot + 1] = { x, y }
	end
	for _, f in ipairs(Poly(root, top, th, col)) do P[#P + 1] = f end
	for _, f in ipairs(Poly(root, bot, th, col)) do P[#P + 1] = f end
	P[#P + 1] = Ring(root, 0, 0, 6 * k, th, col)
	P[#P + 1] = Seg(root, -9 * k, -9 * k, 9 * k, 9 * k, th, col)
	return P
end

function ICONS.menu(root, col, k)
	do
		local P = SvgIcon(root, "menu", 22, 0.7, col)
		if P then return P end
	end
	local P, th = {}, 2.4 * k
	for _, y in ipairs({ -6, 0, 6 }) do
		P[#P + 1] = Box(root, -8 * k, y * k - th / 2, 16 * k, th, col, th / 2)
	end
	return P
end

function ICONS.cloud(root, col)
	return {
		Circle(root, -6, 2, 11.6, col),
		Circle(root, 1, -2, 14.4, col),
		Circle(root, 7.5, 2.5, 10.4, col),
		Box(root, -11, 1, 23.5, 6.8, col, 3.8),
	}
end

function ICONS.meeple(root, col)
	local m = Center(root, 0, 0)
	m.Rotation = -16
	return {
		Box(m, -10.5, -4.5, 21, 7, col, 3),
		Box(m, -4.5, -2, 9, 10, col, 2),
		Box(m, -7.5, 3.5, 6, 7.5, col, 2),
		Box(m, 1.5, 3.5, 6, 7.5, col, 2),
		Circle(m, 0, -9, 9.2, col),
	}
end

function ICONS.search(root, col, k)
	do
		local P = SvgIcon(root, "search", 24, 1.1, col)
		if P then return P end
	end
	local th = 2.4 * k
	return {
		Ring(root, -1 * k, -1 * k, 16 * k, th, col),
		Seg(root, 5 * k, 5 * k, 9.5 * k, 9.5 * k, th, col),
	}
end

local function Heart(parent, cx, cy, s, color)
	local root = Center(parent, cx, cy)
	local sq = Box(root, 0, 0, 1, 1, color, 0)
	sq.AnchorPoint = Vector2.new(0.5, 0.5)
	sq.Rotation = 45
	local c1, c2 = Circle(root, 0, 0, 1, color), Circle(root, 0, 0, 1, color)
	local h = {}
	function h.set(sz)
		local L = 1.2 * sz
		local oy = 0.27 * sz
		local m = L * math.sqrt(2) / 4
		sq.Size = UD(L, L)
		sq.Position = UD(0, oy)
		c1.Size = UD(L, L)
		c1.Position = UD(-m, oy - m)
		c2.Size = UD(L, L)
		c2.Position = UD(m, oy - m)
	end
	h.set(s)
	return h
end

local function Spark(parent, cx, cy, color)
	local root = Center(parent, cx, cy)
	local a, b = Box(root, 0, 0, 1, 2.2, color, 1), Box(root, 0, 0, 2.2, 1, color, 1)
	a.AnchorPoint = Vector2.new(0.5, 0.5)
	b.AnchorPoint = Vector2.new(0.5, 0.5)
	local s = {}
	function s.set(r)
		a.Size = UD(2 * r, 2.2)
		b.Size = UD(2.2, 2 * r)
	end
	s.set(5.5)
	return s
end

--==================================================================================================
-- root gui
--==================================================================================================
local gui = Instance.new("ScreenGui")
gui.Name = "NekoMenu"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 1000
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

local holder = Instance.new("Frame")
holder.Name = "Holder"
holder.BackgroundTransparency = 1
holder.Size = UD(WIN_W, WIN_H)
holder.AnchorPoint = Vector2.new(0, 0)
holder.Position = UD(0, 0)
holder.Parent = gui
local dragOff, dragStartOff = Vector2.new(0, 0), Vector2.new(0, 0)

local rootScale = Instance.new("UIScale")
rootScale.Parent = holder

-- The window is a plain Frame (crisp text). A CanvasGroup is only used while the window fades in/out:
-- the Frame is moved into it for the transition and moved back once settled.
local win = Instance.new("Frame")
win.Name = "Window"
win.BackgroundTransparency = 1
win.BorderSizePixel = 0
win.Size = UDim2.fromScale(1, 1)
win.Parent = holder

local canvas = Instance.new("CanvasGroup")
canvas.Name = "FadeCanvas"
canvas.BackgroundTransparency = 1
canvas.BorderSizePixel = 0
canvas.Size = UDim2.fromScale(1, 1)
canvas.Parent = holder

-- window body + pink top rim (the body sits 2px lower, so the rim shows along the top edge)
useAccent(Box(win, 0, 0, WIN_W, WIN_H, COL.TopBorder, 16), "BackgroundColor3", "border")
local bodyBg = Box(win, 0, 2, WIN_W, WIN_H - 2, COL.WindowBg, 16)

local glowClip = Box(win, 14, 0, WIN_W - 28, 2, Color3.new(), 0)
glowClip.BackgroundTransparency = 1
glowClip.ClipsDescendants = true
local glow = Box(glowClip, 0, 0, 280, 2, rgb(255, 235, 245), 0)
do
	local g = Instance.new("UIGradient")
	g.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.5, 0.41),
		NumberSequenceKeypoint.new(1, 1),
	})
	g.Parent = glow
end

-- dragging (any panel / background)
local dragging, dragStart = false, nil
local function makeDraggable(f)
	f.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			dragStartOff = dragOff
		end
	end)
end
makeDraggable(bodyBg)

-- background image (set under Miscellaneous > Menu); sits behind every panel
bgState.img = Instance.new("ImageLabel")
bgState.img.Name = "Background"
bgState.img.BackgroundTransparency = 1
bgState.img.BorderSizePixel = 0
bgState.img.Position = UD(0, 2)
bgState.img.Size = UD(WIN_W, WIN_H - 2)
bgState.img.ScaleType = Enum.ScaleType.Crop
bgState.img.ImageColor3 = Color3.new(0.78, 0.78, 0.8)
bgState.img.Visible = false
corner(bgState.img, 16)
bgState.img.Parent = win

-- Swallows the mouse wheel over the whole window (sidebar, top bar ...) so it never reaches the game camera.
local wheelSink = Instance.new("ScrollingFrame")
wheelSink.Name = "WheelSink"
wheelSink.BackgroundTransparency = 1
wheelSink.BorderSizePixel = 0
wheelSink.Size = UD(WIN_W, WIN_H)
wheelSink.ScrollBarThickness = 0
wheelSink.CanvasSize = UD(0, WIN_H * 4)
wheelSink.ElasticBehavior = Enum.ElasticBehavior.Never
wheelSink.Parent = win
makeDraggable(wheelSink)

UserInputService.InputChanged:Connect(function(input)
	if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
		local d = input.Position - dragStart
		dragOff = dragStartOff + Vector2.new(d.X, d.Y)
	end
end)
UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = false
	end
end)

--==================================================================================================
-- popup layer (combo lists)
--==================================================================================================
local popup = { open = false, p = newSpring(0), hl = newSpring(0), items = {} }
local closePopup, openPopup, updatePopup
do
local POP_PAD, POP_ITEM_H, POP_GAP = 5, 32, 2

local popLayer = Instance.new("Frame")
popLayer.BackgroundTransparency = 1
popLayer.Size = UDim2.fromScale(1, 1)
popLayer.Visible = false
popLayer.ZIndex = 20
popLayer.Parent = holder

local catcher = ClickArea(popLayer, -3000, -3000, 7061, 6689)
local popOuter = Box(popLayer, 0, 0, 100, 100, rgb(58, 62, 78), 16)
local popIn = Instance.new("Frame")
popIn.BackgroundColor3 = COL.PopupBg
popIn.BorderSizePixel = 0
popIn.ClipsDescendants = true
popIn.Position = UD(1, 1)
popIn.Size = UDim2.new(1, -2, 1, -2)
corner(popIn, 15)
popIn.Parent = popOuter
local popHL = Box(popIn, 0, 0, 10, POP_ITEM_H, rgb(60, 64, 84), 12)

function closePopup()
	popup.open = false
	popLayer.Visible = false
end

local function selectPopup(i)
	if not popup.open then return end
	cfg[popup.key] = i
	playSound("rbxasset://sounds/switch.wav", 0.2, 1.0)
	if popup.onSet then popup.onSet(i) end
	closePopup()
end

-- which item is under the mouse (nil = none)
local function popupIndexAt()
	if not popup.open or not popup.itemsList or not mouseOver(popOuter) then return nil end
	local sc = rootScale.Scale
	local m = UserInputService:GetMouseLocation()
	local k = math.floor((m.Y - (popOuter.AbsolutePosition.Y + POP_PAD * sc)) / ((POP_ITEM_H + POP_GAP) * sc))
	if k >= 0 and k < #popup.itemsList then return k + 1 end
	return nil
end

-- the catcher only gets the press when no item did: pick by position, otherwise just close
catcher.MouseButton1Down:Connect(function()
	local i = popupIndexAt()
	if i then selectPopup(i) else closePopup() end
end)

function openPopup(anchor, items, key, w, onSet)
	for _, it in ipairs(popup.items) do it.btn:Destroy() end
	popup.items = {}
	popup.anchor, popup.itemsList, popup.key, popup.w, popup.onSet = anchor, items, key, w, onSet
	popup.p = newSpring(0)
	popup.hl = newSpring(cfg[key] - 1)
	for i, name in ipairs(items) do
		local btn = ClickArea(popIn, POP_PAD - 1, POP_PAD - 1 + (i - 1) * (POP_ITEM_H + POP_GAP), w - POP_PAD * 2, POP_ITEM_H)
		local lab = Label(btn, name, 11, POP_ITEM_H / 2, 18.5, COL.Text, FONT.Semi)
		local it = { btn = btn, label = lab, hov = newSpring(0) }
		btn.MouseButton1Click:Connect(function() selectPopup(i) end)
		popup.items[i] = it
	end
	popup.open = true
	popLayer.Visible = true
end

function updatePopup()
	if not popup.open then return end
	local anchor = popup.anchor
	if not anchor or not anchor.Parent then closePopup() return end
	local sc = rootScale.Scale
	local a = (anchor.AbsolutePosition - holder.AbsolutePosition) / sc
	local w, h = popup.w, 37
	local count = #popup.itemsList
	local step = POP_ITEM_H + POP_GAP
	local fullH = count * POP_ITEM_H + (count - 1) * POP_GAP + POP_PAD * 2
	local p = stepSpring(popup.p, 1, 15, 0.45)
	local sy = math.max(p, 0.03)
	local pw = w * (0.9 + 0.1 * p)
	local pa = sat(p * 2.5)

	popOuter.Position = UD(a.X + (w - pw) / 2, a.Y + h + 6)
	popOuter.Size = UD(pw, fullH * sy)
	popOuter.BackgroundTransparency = 1 - pa
	popIn.BackgroundTransparency = 1 - pa

	local hovIdx
	if mouseOver(popOuter) then
		local m = UserInputService:GetMouseLocation()
		local k = math.floor((m.Y - (popOuter.AbsolutePosition.Y + POP_PAD * sc)) / (step * sc))
		if k >= 0 and k < count then hovIdx = k + 1 end
	end
	local sel = cfg[popup.key]
	local hl = stepSpring(popup.hl, (hovIdx or sel) - 1, 20, 0.55)
	popHL.Position = UD(POP_PAD - 1, POP_PAD - 1 + hl * step)
	popHL.Size = UD(pw - POP_PAD * 2, POP_ITEM_H)
	popHL.BackgroundTransparency = 1 - pa

	for i, it in ipairs(popup.items) do
		local ih = stepSpring(it.hov, hovIdx == i and 1 or 0, 16, 0.55)
		local ia = sat(p * 3 - (i - 1) * 0.35)
		it.btn.Position = UD(POP_PAD - 1, POP_PAD - 1 + (i - 1) * step)
		it.btn.Size = UD(pw - POP_PAD * 2, POP_ITEM_H)
		local tc = (i == sel) and COL.Accent or rgb(190, 194, 208):Lerp(COL.Text, sat(ih))
		it.label.TextColor3 = tc
		it.label.TextTransparency = 1 - ia * pa
		it.label.Position = UD(11 + ih * 4 + (1 - ia) * 12, POP_ITEM_H / 2 + (1 - ia) * 6)
	end
end
end

--==================================================================================================
-- sidebar
--==================================================================================================
local nav = { items = {}, sel = newSpring(L.navY0), selJ = newJelly() }
local logo = {}

-- logo card -----------------------------------------------------------------------------------------
-- logo + profile column (hidden in the compact layout)
bgState.side = Box(win, 0, 0, WIN_W, WIN_H, Color3.new(), 0)
bgState.side.BackgroundTransparency = 1
bgState.side.Visible = not L.compact

local logoPanel = Panel(bgState.side, 12, 12, 302, 180, 16)
makeDraggable(logoPanel)

local function buildLogo(parent)
	local c = Center(parent, 157, 60)
	local scale = Instance.new("UIScale")
	scale.Parent = c

	local blobs = {
		{ -50, -4, 25 }, { -22, -16, 9 }, { 4, -18, 10 }, { 32, -17, 10 }, { 59, 2, 12 },
		{ 52, 18, 10 }, { 20, 22, 9 }, { -16, 22, 9 }, { -42, 15, 12 },
	}
	local function body(oy, grow, color)
		for _, b in ipairs(blobs) do Circle(c, b[1], oy + b[2], (b[3] + grow) * 2, color) end
		Box(c, -46 - grow, -16 + oy - grow, 112 + grow * 2, 46 + grow * 2, color, 18 + grow)
	end
	body(3.5, 1.5, rgb(232, 160, 196))
	body(0, 1.5, rgb(244, 204, 224))
	body(0, 0, rgb(254, 248, 251))

	-- pink starburst (three squares 30 degrees apart = 12 points) with a paw print
	local paw = Center(c, -50, -5)
	local burst = Center(paw, 0, 0)
	for i = 0, 2 do
		local sq = Box(burst, 0, 0, 35, 35, rgb(243, 140, 182), 5)
		sq.AnchorPoint = Vector2.new(0.5, 0.5)
		sq.Rotation = i * 30
	end
	local pad = rgb(253, 208, 226)
	Circle(paw, 1, 6, 15, pad)
	Circle(paw, -9, -2, 7.2, pad)
	Circle(paw, -4, -8.5, 7.2, pad)
	Circle(paw, 3.5, -9, 7.2, pad)
	Circle(paw, 9.5, -3, 7.2, pad)

	-- confetti
	local heart1 = Heart(c, -9, -23, 4.2, rgb(168, 128, 232))
	local spark = Spark(c, 30, -21, rgb(214, 188, 240))
	Circle(c, 20, -22, 3.2, rgb(150, 206, 236))
	Circle(c, 47, -21, 3.6, rgb(240, 150, 190))
	local pink = rgb(236, 150, 186)
	Poly(c, bezier({ 50, -11 }, { 54, -15 }, { 57, -7 }, { 61, -11 }, 10), 1.4, pink)
	Seg(c, 58, -4, 64, -4, 1.4, pink)
	Seg(c, 64, -4, 61, 4, 1.4, pink)
	Box(c, -40, 20, 7, 4, rgb(146, 192, 240), 2)
	Circle(c, -12, 22, 2.8, rgb(200, 170, 230))
	Circle(c, 58, 14, 2.8, rgb(150, 206, 236))
	local heart2 = Heart(c, 52, 24, 3.6, rgb(236, 76, 118))
	Poly(c, arcPts(25, 19, 6.5, math.pi * 0.12, math.pi * 0.88, 10), 2.4, rgb(244, 176, 96))

	-- chunky "neko"
	local word = { "n", "e", "k", "o" }
	local letters = { rgb(240, 108, 158), rgb(242, 122, 156), rgb(244, 136, 150), rgb(245, 150, 138) }
	local xs, x = {}, -44
	for i, ch in ipairs(word) do
		xs[i] = x
		x += measure(ch, 48, "Bold") - 5
	end
	for i, ch in ipairs(word) do
		local o = Label(c, ch, xs[i] + 1.2, 4, 48, rgb(255, 252, 253), FONT.Bold)
		local s = Instance.new("UIStroke")
		s.Color = rgb(255, 252, 253)
		s.Thickness = 3.5
		s.LineJoinMode = Enum.LineJoinMode.Round
		s.Parent = o
	end
	for i, ch in ipairs(word) do
		Label(c, ch, xs[i] + 1.2, 4, 48, letters[i], FONT.Bold)
	end
	Label(c, "ネコ", -21, -12, 10.5, rgb(236, 112, 160), FONT.Bold)
	Seg(c, -28, -15, -25, -12, 1.3, rgb(236, 112, 160))

	local function update(t, jx, jy)
		local bob = math.sin(t * 1.7) * 1.6
		c.Position = UD(157, 60 + bob)
		scale.Scale = (jx + jy) / 2
		burst.Rotation = math.deg(0.1 + t * 0.35)
		heart1.set(4.2 * (1 + 0.1 * math.sin(t * 4)))
		spark.set(5.5 * (0.8 + 0.2 * math.sin(t * 3 + 1)))
		heart2.set(3.6 * (1 + 0.12 * math.sin(t * 4 + 2)))
	end
	return update
end

logo.update = buildLogo(bgState.side)
logo.btn = ClickArea(bgState.side, 82, 26, 150, 70)
logo.st = bind(logo.btn)
setTip(logo.btn, "neko for Roblox")
logo.js = newJelly()
logo.btn.InputBegan:Connect(function(i)
	if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
		logo.js.y.x = 0.82
		logo.js.y.v = 0
	end
end)

Box(bgState.side, 34, 108, 246, 1, COL.LogoSep, 0)
useAccent(Label(bgState.side, "Neko for Roblox!", 157, 123.5, 18.8, COL.Accent, FONT.Semi, 0.5), "TextColor3")
Label(bgState.side, "09/06/2026", 157, 144.5, 18.4, rgb(170, 174, 186), FONT.Medium, 0.5)

-- profile card --------------------------------------------------------------------------------------
local profPanel = Panel(bgState.side, 12, 194, 302, 296, 16)
makeDraggable(profPanel)

local avatar = {}
local profile = {}
do
	-- headshot of the local player (round), with a soft placeholder until the image has loaded
	local c = Center(bgState.side, 52, 244)
	avatar.scale = Instance.new("UIScale")
	avatar.scale.Parent = c
	Circle(c, 0, 0, 50, rgb(206, 206, 200))
	local img = Instance.new("ImageLabel")
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.Size = UD(50, 50)
	img.Position = UD(-25, -25)
	img.ScaleType = Enum.ScaleType.Crop
	corner(img, 25)
	img.Parent = c
	local ring = Instance.new("UIStroke")
	ring.Color = rgb(222, 222, 218)
	ring.Thickness = 1.5
	ring.Parent = img
	avatar.img = img
	avatar.btn = ClickArea(bgState.side, 26, 218, 52, 52)
	avatar.st = bind(avatar.btn)
	setTip(avatar.btn, "Your Roblox profile")
	avatar.s = newSpring(1)
end
do
	-- display name / @username / subtitle (long names are cut with "...")
	local function fixed(text, cy, size, color, font)
		local l = Label(bgState.side, text, 88, cy, size, color, font)
		l.AutomaticSize = Enum.AutomaticSize.None
		l.Size = UD(196, math.ceil(size * 1.4 / 2) * 2)
		l.TextTruncate = Enum.TextTruncate.AtEnd
		return l
	end
	profile.nameL = fixed("Player", 226, 19.3, COL.Accent, FONT.Semi)
	useAccent(profile.nameL, "TextColor3")
	profile.userL = fixed("@player", 246, 15.6, rgb(118, 122, 136), FONT.Medium)
	profile.subL = fixed("7 days remaining", 267, 17, rgb(160, 164, 176), FONT.Medium)

	local lp = Players.LocalPlayer
	local function refresh()
		profile.nameL.Text = lp.DisplayName ~= "" and lp.DisplayName or lp.Name
		profile.userL.Text = "@" .. lp.Name
		-- rbxthumb loads the headshot straight from Roblox, no yielding call needed
		avatar.img.Image = "rbxthumb://type=AvatarHeadShot&id=" .. lp.UserId .. "&w=150&h=150"
	end
	refresh()
	lp:GetPropertyChangedSignal("DisplayName"):Connect(refresh)
end

-- navigation card -----------------------------------------------------------------------------------
local navPanel = Panel(win, L.nav[1], L.nav[2], L.nav[3], L.nav[4], 16)
makeDraggable(navPanel)

nav.pill = Box(win, L.navCx - L.navW / 2, L.navY0 - 24.5, L.navW, 49, COL.Pill, 24.5)
nav.pill.AnchorPoint = Vector2.new(0.5, 0.5)

for i = 1, 5 do
	local cy = L.navY0 + (i - 1) * L.navStep
	local it = { cy = cy, act = newSpring(i == 1 and 1 or 0), hov = newSpring(0), ic = newSpring(1),
		ghostS = newSpring(0), gj = newJelly() }
	local g = Box(win, L.navCx - L.navW / 2, cy - 24.5, L.navW, 49, COL.PillHover, 24.5)
	g.AnchorPoint = Vector2.new(0.5, 0.5)
	g.Position = UD(L.navCx, cy)
	g.BackgroundTransparency = 1
	it.ghost = g
	nav.items[i] = it
end
for i, it in ipairs(nav.items) do
	local ic = Center(win, L.navIconX, it.cy)
	it.iconScale = Instance.new("UIScale")
	it.iconScale.Parent = ic
	if i == 1 then it.parts = ICONS.locate(ic, COL.NavText, 22 / 24)
	elseif i == 2 then it.parts = ICONS.eyeoff(ic, COL.NavText, 22 / 24)
	elseif i == 3 then it.parts = ICONS.menu(ic, COL.NavText, 22 / 24)
	elseif i == 4 then
		local cc = Center(ic, 0, -1)
		it.parts = ICONS.cloud(cc, COL.NavText)
	else
		local cc = Center(ic, 0, -1)
		it.parts = ICONS.meeple(cc, COL.NavText)
	end
	it.label = Label(win, NAV_NAMES[i], 78, it.cy, 19.3, COL.NavText, FONT.Semi)
	it.label.Visible = L.labels
	it.btn = ClickArea(win, L.navCx - L.navW / 2, it.cy - 24.5, L.navW, 49)
	if not L.labels then setTip(it.btn, NAV_NAMES[i]) end
	it.st = bind(it.btn)
end

--==================================================================================================
-- top bar
--==================================================================================================
local topPanel = Panel(win, L.cx0, 12, L.cx1, 94, 16)
makeDraggable(topPanel)

local topbar = { tabs = {}, L = newSpring(L.tabX), R = newSpring(L.tabX + 80), pillJ = newJelly() }
topbar.pill = Box(win, L.tabX, 30, 80, 46, COL.Pill, 23)
topbar.pill.AnchorPoint = Vector2.new(0.5, 0.5)

-- search box
local sb = {}
sb.bg = Box(win, L.sbL, 31, 202, 43, rgb(64, 69, 89), 21.5)
sb.stroke = Instance.new("UIStroke")
sb.stroke.Color = COL.Accent
useAccent(sb.stroke, "Color")
sb.stroke.Thickness = 1.5
sb.stroke.Transparency = 1
sb.stroke.Parent = sb.bg
sb.click = ClickArea(win, L.sbL, 31, 202, 43)
sb.st = bind(sb.click)
setTip(sb.click, "Filter options by name")
sb.icon = Center(win, L.sbL + 30, 52)
sb.iconScale = Instance.new("UIScale")
sb.iconScale.Parent = sb.icon
sb.parts = ICONS.search(sb.icon, rgb(218, 222, 242), 1)
sb.box = Instance.new("TextBox")
sb.box.BackgroundTransparency = 1
sb.box.BorderSizePixel = 0
sb.box.ClearTextOnFocus = false
sb.box.PlaceholderText = "Search"
sb.box.PlaceholderColor3 = rgb(170, 175, 196)
sb.box.Text = ""
sb.box.TextColor3 = rgb(222, 226, 240)
sb.box.FontFace = FONT.Medium
sb.box.TextSize = px(19.2)
sb.box.TextXAlignment = Enum.TextXAlignment.Left
sb.box.ClipsDescendants = true
sb.box.AnchorPoint = Vector2.new(0, 0.5)
sb.box.Position = UD(L.sbL + 54, 52.5)
sb.box.Size = UD(126, 26)
sb.box.Parent = win
sb.f = newSpring(0)
sb.h = newSpring(0)
sb.i = newSpring(1)
sb.focused = false
sb.click.MouseButton1Click:Connect(function() sb.box:CaptureFocus() end)
sb.box.Focused:Connect(function() sb.focused = true end)
sb.box.FocusLost:Connect(function() sb.focused = false end)

--==================================================================================================
-- content panel
--==================================================================================================
local contentPanel = Panel(win, L.cx0, 108, L.cx1, L.cy1, 16)

local scroll = Instance.new("ScrollingFrame")
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.Position = UD(L.cx0, 108)
scroll.Size = UD(729, L.viewH)
scroll.ScrollBarThickness = 0
scroll.ScrollingEnabled = true
scroll.ScrollingDirection = Enum.ScrollingDirection.Y
scroll.ElasticBehavior = Enum.ElasticBehavior.Never
scroll.Active = true
scroll.CanvasSize = UD(0, 0)
scroll.ClipsDescendants = true
scroll.Parent = win

local function fadeFrame(y, h, color, topOpaque)
	local f = Box(win, L.cx0 + 18, y, 694, h, color, 0)
	f.BackgroundTransparency = 1
	local g = Instance.new("UIGradient")
	g.Rotation = 90
	g.Transparency = topOpaque
		and NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
		or NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0) })
	g.Parent = f
	return f
end
local fadeTop = fadeFrame(108, 42, COL.Panel, true)
local fadeBot = fadeFrame(L.cy1 - 71, 70, COL.Card, false)
local fadeTS, fadeBS = newSpring(0), newSpring(0)

-- minimise button (top bar) and resize grip (bottom-right corner)
do
	local mx, my = L.sbL - 46, 53
	local mini = Circle(win, mx, my, 30, COL.Control)
	local bar = Box(mini, 9, 14, 12, 2, COL.ControlText, 1)
	local miniBtn = ClickArea(win, mx - 15, my - 15, 30, 30)
	setTip(miniBtn, "Minimise to the floating icon")
	miniBtn.MouseEnter:Connect(function()
		mini.BackgroundColor3 = COL.ControlHov
		bar.BackgroundColor3 = COL.Accent
	end)
	miniBtn.MouseLeave:Connect(function()
		mini.BackgroundColor3 = COL.Control
		bar.BackgroundColor3 = COL.ControlText
	end)
	miniBtn.MouseButton1Click:Connect(function() setOpen(false) end)

	local gx, gy = WIN_W - 30, WIN_H - 30
	local gripLines = {}
	for i = 1, 3 do
		gripLines[i] = Seg(win, gx + 22, gy + 22 - i * 6, gx + 22 - i * 6, gy + 22, 2.4, rgb(118, 122, 136))
	end
	local grip = ClickArea(win, gx, gy, 26, 26)
	setTip(grip, "Drag to resize the menu")
	grip.MouseEnter:Connect(function() for _, l in ipairs(gripLines) do l.BackgroundColor3 = COL.Accent end end)
	grip.MouseLeave:Connect(function() for _, l in ipairs(gripLines) do l.BackgroundColor3 = rgb(118, 122, 136) end end)

	local rs -- active resize: start mouse position, scale, size multiplier and window offset
	grip.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			rs = { m = i.Position, total = rootScale.Scale, mul = cfg.sizeMul, off = dragOff }
		end
	end)
	UserInputService.InputChanged:Connect(function(i)
		if rs and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
			local d = i.Position - rs.m
			local newTotal = rs.total + (d.X + d.Y * WIN_W / WIN_H) / 2 / WIN_W
			cfg.sizeMul = clamp(rs.mul * newTotal / rs.total, 0.5, 1.6)
			local total2 = rs.total * cfg.sizeMul / rs.mul
			-- keep the top-left corner where it is (the window is positioned by its centre)
			dragOff = rs.off + Vector2.new(WIN_W * (total2 - rs.total) / 2, WIN_H * (total2 - rs.total) / 2)
		end
	end)
	UserInputService.InputEnded:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then rs = nil end
	end)
end


--==================================================================================================
-- row widgets
--==================================================================================================
--==================================================================================================
-- persistence: configs (workspace/neko/configs/*.json) + menu preferences (workspace/neko/settings.json)
--==================================================================================================
local refreshConfigs, currentConfigName, saveConfig, loadConfig, createConfig, deleteConfig, loadPrefs, watchPersist
do
local CFG_DIR, PREFS_PATH = "neko/configs", "neko/settings.json"
local persist = { t = 0 }

local function mkfolder(path)
	if isfolder and makefolder and not isfolder(path) then pcall(makefolder, path) end
end

local function clone(v)
	if type(v) == "table" then return { table.unpack(v) } end
	return v
end
local DEFAULTS = {}
for k, v in pairs(cfg) do DEFAULTS[k] = clone(v) end

local PREF_KEYS = {
	autoload = true, autosave = true, menuKey = true, uiScale = true, uiSounds = true,
	accent = true, accentHue = true, watermark = true, keybindList = true,
	bgImage = true, bgOpacity = true, iconImage = true, compact = true, sizeMul = true, snowAmount = true, snowMode = true,
}
local NO_CONFIG = { cfgName = true, config = true }
local KEYFIELDS = { aimKey = true, silentKey = true, trigKey = true, noclipKey = true }
local function inConfig(k) return not PREF_KEYS[k] and not NO_CONFIG[k] end

local function cfgToTable()
	local out = {}
	for k, v in pairs(cfg) do
		if inConfig(k) then out[k] = v end
	end
	return out
end

local function applyConfigTable(data)
	for k, d in pairs(DEFAULTS) do
		if inConfig(k) then cfg[k] = clone(d) end
	end
	for k in pairs(KEYFIELDS) do cfg[k] = nil end
	for k, v in pairs(data) do
		if inConfig(k) then
			if KEYFIELDS[k] then
				if type(v) == "string" then cfg[k] = v end
			elseif DEFAULTS[k] ~= nil and type(v) == type(DEFAULTS[k]) and type(v) ~= "table" then
				cfg[k] = v
			end
		end
	end
end

local function cleanName(n)
	n = tostring(n or ""):gsub("[^%w%-_ ]", "")
	n = n:gsub("^%s+", ""):gsub("%s+$", "")
	return n
end
local function configPath(name) return CFG_DIR .. "/" .. name .. ".json" end

function refreshConfigs()
	local list, seen = { "default" }, { default = true }
	if listfiles and isfolder and isfolder(CFG_DIR) then
		local ok, files = pcall(listfiles, CFG_DIR)
		if ok and type(files) == "table" then
			table.sort(files)
			for _, f in ipairs(files) do
				local n = f:match("([^/\\]+)%.json$")
				if n and not seen[n] then
					seen[n] = true
					list[#list + 1] = n
				end
			end
		end
	end
	local cur = LISTS.Configs[cfg.config]
	for i = #LISTS.Configs, 1, -1 do LISTS.Configs[i] = nil end -- same table: open dropdowns see it
	for i, n in ipairs(list) do LISTS.Configs[i] = n end
	cfg.config = table.find(LISTS.Configs, cur) or 1
end

function currentConfigName() return LISTS.Configs[cfg.config] or "default" end

function saveConfig(name, silent)
	if not writefile then
		if not silent then notify("File access is not available here", "Config") end
		return false
	end
	local ok, err = pcall(function()
		mkfolder("neko")
		mkfolder(CFG_DIR)
		writefile(configPath(name), HttpService:JSONEncode(cfgToTable()))
	end)
	if not ok then
		warn("[neko] save failed: " .. tostring(err))
		if not silent then notify("Could not save the config", "Config") end
		return false
	end
	refreshConfigs()
	if not silent then notify('Saved "' .. name .. '"', "Config") end
	return true
end

function loadConfig(name, silent)
	local data
	if isfile and readfile and isfile(configPath(name)) then
		local ok, res = pcall(function() return HttpService:JSONDecode(readfile(configPath(name))) end)
		if ok and type(res) == "table" then data = res end
	end
	if not data and name == "default" then data = {} end
	if not data then
		if not silent then notify('"' .. name .. '" was not found', "Config") end
		return false
	end
	applyConfigTable(data)
	persist.sc, persist.dirty = nil, nil -- loading must not trigger an autosave
	if not silent then notify('Loaded "' .. name .. '"', "Config") end
	return true
end

function createConfig(text)
	local name = cleanName(text)
	if name == "" then
		notify("Type a name first", "Config")
		return
	end
	cfg.cfgName = ""
	if saveConfig(name, true) then
		cfg.config = table.find(LISTS.Configs, name) or cfg.config
		notify('Created "' .. name .. '"', "Config")
	end
end

function deleteConfig(name)
	if name == "default" or not (delfile and isfile) or not isfile(configPath(name)) then
		notify("Nothing to delete", "Config")
		return
	end
	pcall(delfile, configPath(name))
	refreshConfigs()
	notify('Deleted "' .. name .. '"', "Config")
end

local function savePrefs()
	if not writefile then return end
	pcall(function()
		mkfolder("neko")
		local out = { configName = currentConfigName() }
		for k in pairs(PREF_KEYS) do out[k] = cfg[k] end
		writefile(PREFS_PATH, HttpService:JSONEncode(out))
	end)
end

function loadPrefs()
	if not (isfile and readfile and isfile(PREFS_PATH)) then return end
	local ok, d = pcall(function() return HttpService:JSONDecode(readfile(PREFS_PATH)) end)
	if not ok or type(d) ~= "table" then return end
	for k in pairs(PREF_KEYS) do
		if d[k] ~= nil and type(d[k]) == type(DEFAULTS[k]) then cfg[k] = d[k] end
	end
	if type(cfg.accent) ~= "table" or #cfg.accent < 3 then cfg.accent = clone(DEFAULTS.accent) end
	cfg.uiScale = clamp(math.floor(cfg.uiScale), 1, #SCALE_VALUES)
	if type(d.configName) == "string" then cfg.config = table.find(LISTS.Configs, d.configName) or cfg.config end
	syncAccent()
end

local function sigOf(t)
	local ok, str = pcall(function() return HttpService:JSONEncode(t) end)
	return ok and str or ""
end

-- autosave (debounced) + saving preferences when they change
function watchPersist()
	persist.t += dt
	if persist.t < 0.4 then return end
	persist.t = 0
	local sc = sigOf(cfgToTable())
	if persist.sc == nil then
		persist.sc = sc
	elseif sc ~= persist.sc then
		persist.sc, persist.dirty = sc, gTime
	end
	local prefs = { configName = currentConfigName() }
	for k in pairs(PREF_KEYS) do prefs[k] = cfg[k] end
	local sp = sigOf(prefs)
	if persist.sp == nil then
		persist.sp = sp
	elseif sp ~= persist.sp then
		persist.sp = sp
		savePrefs()
	end
	if persist.dirty and gTime - persist.dirty > 1.2 then
		persist.dirty = nil
		if cfg.autosave then saveConfig(currentConfigName(), true) end
	end
end
end

local function passFilter(title)
	if search == "" then return true end
	return string.find(string.lower(title), string.lower(search), 1, true) ~= nil
end

local function newSection(title)
	local sec = { title = title, rows = {}, open = true, openT = newSpring(1), hv = newSpring(0) }
	local card = Instance.new("Frame")
	card.ClipsDescendants = true
	card.BorderSizePixel = 0
	card.BackgroundColor3 = COL.Card
	card.Position = UD(18, 22)
	card.Size = UD(694, 58)
	corner(card, 12)
	card.Parent = scroll
	sec.card = card
	sec.titleL = Label(card, title, 24, 32, 19, COL.SecTitle, FONT.Semi)
	sec.chev = Chevron(card, 651, 31, 5.5, 2.2, rgb(184, 187, 198))
	sec.sepH = Box(card, 20, 52, 656, 1, COL.Separator, 0)
	local hdr = ClickArea(card, 0, 0, 694, 52)
	-- header always above the rows (collapsed rows slide under it) so the ^ stays visible and clickable
	sec.titleL.ZIndex, sec.chev.frame.ZIndex, sec.sepH.ZIndex, hdr.ZIndex = 10, 10, 10, 10
	-- fade-in is a cover in the panel colour (no CanvasGroup -> text stays sharp)
	local cover = Box(card, 0, 0, 694, 58, COL.Panel, 12)
	cover.Size = UDim2.fromScale(1, 1)
	cover.ZIndex = 20
	sec.cover = cover
	sec.hs = bind(hdr)
	setTip(hdr, "Click to collapse / expand")
	hdr.MouseButton1Click:Connect(function() sec.open = not sec.open end)
	sections[#sections + 1] = sec
	return sec
end

local function newRow(sec, title, desc)
	local row = { title = title, sec = sec, hvS = newSpring(0), visible = true }
	local g = Instance.new("Frame")
	g.BackgroundTransparency = 1
	g.BorderSizePixel = 0
	g.Size = UD(694, ROW_H)
	g.Parent = sec.card
	row.group = g
	row.sep = Box(g, 20, 0, 656, 3, COL.RowSep, 1.5)
	row.wash = Box(g, 14, 6.5, 666, 66, Color3.new(1, 1, 1), 12)
	row.wash.BackgroundTransparency = 1
	row.texts = Instance.new("Frame")
	row.texts.BackgroundTransparency = 1
	row.texts.Size = UDim2.fromScale(1, 1)
	row.texts.Parent = g
	row.ctrl = Instance.new("Frame")
	row.ctrl.BackgroundTransparency = 1
	row.ctrl.Size = UDim2.fromScale(1, 1)
	row.ctrl.Parent = g
	Label(row.texts, title, 33, 34.5, 19.3, COL.Text, FONT.Bold)
	Label(row.texts, desc, 33, 55.5, 19, COL.TextDim, FONT.Medium)
	row.cover = Box(g, 0, 0, 694, ROW_H, COL.Card, 0)
	row.cover.Size = UDim2.fromScale(1, 1)
	row.cover.ZIndex = 3
	row.rightX, row.cy = 663, 45.5
	sec.rows[#sec.rows + 1] = row
	return row
end

local function onUpdate(fn) pageUpdaters[#pageUpdaters + 1] = fn end

-- toggle --------------------------------------------------------------------------------------------
local function addToggle(row, key)
	local W, H = 70, 31
	local ctrl = row.ctrl
	local track = Box(ctrl, row.rightX - W / 2, row.cy, W, H, COL.Control, 999)
	track.AnchorPoint = Vector2.new(0.5, 0.5)
	local shadow = Box(ctrl, 0, 0, 25, 25, Color3.new(), 999)
	shadow.AnchorPoint = Vector2.new(0.5, 0.5)
	shadow.BackgroundTransparency = 1 - 50 / 255
	local knob = Box(ctrl, 0, 0, 25, 25, COL.Knob, 999)
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	local hit = ClickArea(ctrl, row.rightX - W, row.cy - H / 2, W, H)
	local st = bind(hit)
	hit.MouseButton1Click:Connect(function()
		cfg[key] = not cfg[key]
		playSound("rbxasset://sounds/switch.wav", 0.2, cfg[key] and 1.25 or 0.9)
	end)

	local init = cfg[key] and 1 or 0
	local tS, cS, hS, pS, js = newSpring(init), newSpring(init), newSpring(0), newSpring(0), newJelly()
	onUpdate(function()
		local on = cfg[key]
		local hov, held = st.poll()
		local target = on and 1 or 0
		local t, vel = stepSpring(tS, target, 15, 0.45)
		local tint = anim(cS, target, 12)
		local hv = anim(hS, hov and 1 or 0)
		local press = stepSpring(pS, held and 1 or 0, 22, 0.5)
		local jx, jy = jelly(js, held, hov, 0.6)
		track.BackgroundColor3 = COL.Control:Lerp(COL.ControlHov, hv):Lerp(COL.Accent, sat(tint))
		Place(track, row.rightX - W / 2, row.cy, W * jx, H * jy)

		local tc = sat(t)
		local over = math.abs(t - tc)
		local stretch = 1 + math.min(math.abs(vel) * 0.045, 0.5)
		local grow = press * 4
		local krx = math.max(12.5 * (stretch - over * 1.6), 7) + grow
		local kry = 12.5 / math.sqrt(stretch) * (1 + over * 1.2) * (1 - press * 0.06)
		local ax, bx = row.rightX - W, row.rightX
		local kx = lerp(ax + 15.5, bx - 15.5, tc) + (on and -grow or grow)
		Place(knob, kx, row.cy, krx * 2, kry * 2)
		Place(shadow, kx, row.cy + 1.5, krx * 2, kry * 2)
	end)
end

-- combo ---------------------------------------------------------------------------------------------
local function addCombo(row, key, items, w)
	local h = 37
	local ctrl = row.ctrl
	local anchor = Box(ctrl, row.rightX - w, row.cy - h / 2, w, h, Color3.new(), 0)
	anchor.BackgroundTransparency = 1

	local btn = Instance.new("TextButton")
	btn.Text = ""
	btn.AutoButtonColor = false
	btn.BorderSizePixel = 0
	btn.BackgroundColor3 = COL.Control
	btn.AnchorPoint = Vector2.new(0.5, 0.5)
	btn.Position = UD(row.rightX - w / 2, row.cy)
	btn.Size = UD(w, h)
	btn.ClipsDescendants = true
	corner(btn, 999)
	btn.Parent = ctrl
	local st = bind(btn)

	local valL = Label(btn, items[cfg[key]], 16, h / 2, 19.5, COL.ControlText, FONT.Semi)
	local chev = Chevron(ctrl, row.rightX - 28, row.cy + 0.5, 4.6, 2, rgb(172, 174, 188))

	local lastVal = cfg[key]
	local hS, chS, txtS, js = newSpring(0), newSpring(0), newSpring(1), newJelly()
	btn.MouseButton1Click:Connect(function()
		if popup.open and popup.anchor == anchor then closePopup() return end
		openPopup(anchor, items, key, w, nil)
	end)
	onUpdate(function()
		local hov, held = st.poll()
		local isOpen = popup.open and popup.anchor == anchor
		local hv = anim(hS, (hov or isOpen) and 1 or 0)
		local chv = stepSpring(chS, isOpen and 1 or 0, 15, 0.4)
		if lastVal ~= cfg[key] then
			lastVal = cfg[key]
			valL.Text = items[cfg[key]]
			txtS.x, txtS.v = 0, 0
		end
		local tt = stepSpring(txtS, 1, 15, 0.45)
		local jx, jy = jelly(js, held, hov, 0.7)
		btn.BackgroundColor3 = COL.Control:Lerp(COL.ControlHov, hv)
		Place(btn, row.rightX - w / 2, row.cy, w * jx, h * jy)
		valL.Position = UD(16, h / 2 - (1 - tt) * 12)
		valL.TextTransparency = 1 - sat(tt * 1.5)
		chev.frame.Rotation = 180 * (1 - chv)
	end)
end

-- keybind -------------------------------------------------------------------------------------------
local DIGITS = { Zero = "0", One = "1", Two = "2", Three = "3", Four = "4", Five = "5", Six = "6", Seven = "7", Eight = "8", Nine = "9" }
local function inputName(input)
	local ut = input.UserInputType
	if ut == Enum.UserInputType.Keyboard then return DIGITS[input.KeyCode.Name] or input.KeyCode.Name
	elseif ut == Enum.UserInputType.MouseButton2 then return "Mouse 2"
	elseif ut == Enum.UserInputType.MouseButton3 then return "Mouse 3" end
	return nil
end

local function addKey(row, key)
	local h = 31
	local ctrl = row.ctrl
	local btn = Instance.new("TextButton")
	btn.Text = ""
	btn.AutoButtonColor = false
	btn.BorderSizePixel = 0
	btn.BackgroundColor3 = COL.Control
	btn.AnchorPoint = Vector2.new(1, 0.5)
	btn.Position = UD(row.rightX, row.cy)
	btn.Size = UD(60, h)
	corner(btn, 999)
	btn.Parent = ctrl
	local st = bind(btn)
	local rim = Instance.new("UIStroke")
	rim.Color = COL.Accent
	rim.Thickness = 1.5
	rim.Transparency = 1
	rim.Parent = btn
	useAccent(rim, "Color")
	setTip(btn, "Click, then press a key  ·  Esc clears it")

	local labelHolder = Center(btn, 0, h / 2)
	local lab = Label(labelHolder, "Unbound", 0, 0, 18.6, COL.ControlText, FONT.Semi, 0.5)
	local labScale = Instance.new("UIScale")
	labScale.Parent = labelHolder

	local dots = {}
	for i = 1, 3 do
		local d = Circle(btn, 0, 0, 5.2, COL.Accent)
		useAccent(d, "BackgroundColor3")
		d.Visible = false
		dots[i] = d
	end

	local function textOf() return cfg[key] or "Unbound" end
	local labelW = measure(textOf(), 18.6, "Semi")
	local wS, popS, hS, js = newSpring(math.max(labelW + 22, 50)), newSpring(1), newSpring(0), newJelly()

	local function popNow() popS.x, popS.v = 0.6, 0 end
	btn.MouseButton1Click:Connect(function()
		if waiting and waiting.btn == btn then return end
		waiting = {
			btn = btn,
			set = function(name)
				cfg[key] = name
				labelW = measure(textOf(), 18.6, "Semi")
				popNow()
				notify(name and ("Bound to " .. name) or "Key cleared", "Keybind")
			end,
			cancel = function() end,
		}
		popNow()
	end)

	onUpdate(function()
		local hov, held = st.poll()
		local isWait = waiting ~= nil and waiting.btn == btn
		local hv = anim(hS, (hov or isWait) and 1 or 0)
		local txt = textOf()
		if lab.Text ~= txt then
			lab.Text = txt
			labelW = fastMeasure(txt, 18.6, "Semi") -- also follows keys changed by loading a config
		end
		local targetW = isWait and 62 or math.max(labelW + 22, 50)
		local aw = stepSpring(wS, targetW, 15, 0.45)
		local jx, jy = jelly(js, held, hov, 0.8)
		Place(btn, row.rightX - aw * jx / 2, row.cy, aw * jx, h * jy)
		btn.BackgroundColor3 = COL.Control:Lerp(COL.ControlHov, hv)
		labelHolder.Position = UD(aw * jx / 2, h * jy / 2)
		labScale.Scale = stepSpring(popS, 1, 16, 0.32)
		lab.Visible = not isWait
		rim.Transparency = isWait and (1 - (0.45 + 0.3 * math.sin(gTime * 5))) or 1
		for i, d in ipairs(dots) do
			d.Visible = isWait
			if isWait then
				local hop = math.max(0, math.sin(gTime * 7 - (i - 1) * 0.8)) * 4.5
				d.Position = UD(aw * jx / 2 + (i - 2) * 9, h * jy / 2 + 1.5 - hop)
			end
		end
	end)
end

-- slider --------------------------------------------------------------------------------------------
local function addSlider(row, key, mn, mx, fmt)
	local W = 180
	local ctrl = row.ctrl
	local ax = row.rightX - W
	local cy = row.cy

	local track = Box(ctrl, ax + 5, cy - 3, W - 10, 6, COL.Control, 3)
	local fill = useAccent(Box(ctrl, ax + 5, cy - 3, 10, 6, COL.Accent, 3), "BackgroundColor3")
	local halo = useAccent(Circle(ctrl, 0, cy, 10, COL.Accent), "BackgroundColor3")
	local shadow = Circle(ctrl, 0, cy + 1.5, 16, Color3.new())
	shadow.BackgroundTransparency = 1 - 50 / 255
	local knob = Circle(ctrl, 0, cy, 16, COL.Knob)

	local pill = Box(ctrl, 0, cy, 60, 31, COL.Control, 999)
	pill.AnchorPoint = Vector2.new(0.5, 0.5)
	local pillL = Label(pill, "", 0, 15.5, 17.5, COL.ControlText, FONT.Medium, 0.5)
	local pillScale = Instance.new("UIScale")
	pillScale.Parent = pill

	-- click the value to type an exact number
	local editing = false
	local editBox = Instance.new("TextBox")
	editBox.BackgroundTransparency = 1
	editBox.BorderSizePixel = 0
	editBox.Size = UDim2.fromScale(1, 1)
	editBox.FontFace = FONT.Medium
	editBox.TextSize = px(17.5)
	editBox.TextColor3 = COL.Accent
	editBox.ClearTextOnFocus = false
	editBox.Visible = false
	editBox.ZIndex = 5
	editBox.Parent = pill
	useAccent(editBox, "TextColor3")
	local pillBtn = ClickArea(pill, 0, 0, 10, 10)
	pillBtn.Size = UDim2.fromScale(1, 1)
	pillBtn.ZIndex = 4
	setTip(pillBtn, "Click to type a value")
	pillBtn.MouseButton1Click:Connect(function()
		editing = true
		editBox.Text = tostring(math.floor(cfg[key] * 1000 + 0.5) / 1000)
		editBox.Visible = true
		editBox:CaptureFocus()
	end)
	editBox.FocusLost:Connect(function()
		local n = tonumber(editBox.Text)
		if n then cfg[key] = clamp(n, mn, mx) end
		editing = false
		editBox.Visible = false
	end)

	local hit = ClickArea(ctrl, ax, cy - 13, W, 26)
	local st = bind(hit)

	local t0 = (cfg[key] - mn) / (mx - mn)
	local tS, rS, haloS, vwS, psS = newSpring(t0), newSpring(8), newSpring(0), newSpring(0), newSpring(1)
	local first = true

	onUpdate(function()
		local hov, held = st.poll()
		if held then
			local sc = rootScale.Scale
			local ox = hit.AbsolutePosition.X
			local t = sat((st.x() - (ox + 8 * sc)) / ((W - 16) * sc))
			cfg[key] = mn + (mx - mn) * t
		end
		local v = cfg[key]
		local t, vel = stepSpring(tS, (v - mn) / (mx - mn), 18, 0.6)
		local kr = stepSpring(rS, held and 11 or (hov and 9.5 or 8), 18, 0.32)
		local hl = anim(haloS, held and 1 or 0, 12)
		local tc = sat(t)
		local tx0, tx1 = ax + 8, row.rightX - 8
		local kx = lerp(tx0, tx1, tc)
		fill.Size = UD(math.max(kx + 3 - (tx0 - 3), 0), 6)
		fill.Position = UD(tx0 - 3, cy - 3)
		track.Position = UD(tx0 - 3, cy - 3)
		track.Size = UD(tx1 - tx0 + 6, 6)
		halo.Visible = hl > 0.01
		local hd = (kr + 6 * hl) * 2
		Place(halo, kx, cy, hd, hd)
		halo.BackgroundTransparency = 1 - 0.22 * hl
		local sx = 1 + math.min(math.abs(vel) * 0.06, 0.45)
		local krx, kry = kr * sx, kr / math.sqrt(sx)
		Place(knob, kx, cy, krx * 2, kry * 2)
		Place(shadow, kx, cy + 1.5, krx * 2, kry * 2)

		pillL.Visible = not editing
		local buf = string.format(fmt, v)
		if pillL.Text ~= buf then pillL.Text = buf end
		local vw = stepSpring(vwS, fastMeasure(buf, 17.5, "Medium"), 18, 0.6)
		if first then vwS.x, vw, first = fastMeasure(buf, 17.5, "Medium"), fastMeasure(buf, 17.5, "Medium"), false end
		local pw = vw + 26
		Place(pill, ax - 10 - pw / 2, cy, pw, 31)
		pill.BackgroundColor3 = COL.Control:Lerp(COL.ControlHov, hl)
		pillL.Position = UD(pw / 2, 15.5)
		pillL.TextColor3 = COL.ControlText:Lerp(COL.Accent, hl)
		pillScale.Scale = stepSpring(psS, held and 1.1 or 1, 16, 0.3)
	end)
end

-- button --------------------------------------------------------------------------------------------
local function addInput(row, key, placeholder, onSubmit)
	local w, h = 210, 37
	local ctrl = row.ctrl
	local bg = Box(ctrl, row.rightX - w, row.cy - h / 2, w, h, COL.Control, 999)
	local rim = Instance.new("UIStroke")
	rim.Color = COL.Accent
	rim.Thickness = 1.5
	rim.Transparency = 1
	rim.Parent = bg
	useAccent(rim, "Color")
	local box = Instance.new("TextBox")
	box.BackgroundTransparency = 1
	box.BorderSizePixel = 0
	box.Position = UD(row.rightX - w + 18, row.cy - h / 2)
	box.Size = UD(w - 36, h)
	box.FontFace = FONT.Semi
	box.TextSize = px(18.6)
	box.TextColor3 = COL.ControlText
	box.PlaceholderText = placeholder or ""
	box.PlaceholderColor3 = rgb(150, 154, 176)
	box.ClearTextOnFocus = false
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.ClipsDescendants = true
	box.Text = cfg[key] or ""
	box.Parent = ctrl
	local st = bind(box)
	local focused = false
	box.Focused:Connect(function() focused = true end)
	box.FocusLost:Connect(function(enter)
		focused = false
		cfg[key] = box.Text
		if enter and onSubmit then onSubmit(box.Text) end
	end)
	local hS, fS = newSpring(0), newSpring(0)
	onUpdate(function()
		local hov = st.poll()
		local hv = anim(hS, hov and 1 or 0)
		local fv = anim(fS, focused and 1 or 0, 14)
		bg.BackgroundColor3 = COL.Control:Lerp(COL.ControlHov, math.max(hv, fv))
		rim.Transparency = 1 - 0.6 * fv
		if not focused and box.Text ~= (cfg[key] or "") then box.Text = cfg[key] or "" end
	end)
end

local addSwatches, addInfo
do
local ACCENT_PRESETS = {
	{ 228, 146, 192 }, { 178, 150, 235 }, { 104, 176, 238 }, { 104, 208, 170 },
	{ 168, 212, 96 }, { 240, 182, 92 }, { 240, 118, 110 }, { 232, 84, 122 },
}
function addSwatches(row)
	local ctrl = row.ctrl
	local size, gap = 24, 8
	local n = #ACCENT_PRESETS
	local x0 = row.rightX - (n * size + (n - 1) * gap)
	local items = {}
	for i, c in ipairs(ACCENT_PRESETS) do
		local b = Instance.new("TextButton")
		b.Text = ""
		b.AutoButtonColor = false
		b.BorderSizePixel = 0
		b.BackgroundColor3 = Color3.fromRGB(c[1], c[2], c[3])
		b.Size = UD(size, size)
		corner(b, 999)
		b.Parent = ctrl
		local ring = Instance.new("UIStroke")
		ring.Color = rgb(240, 243, 245)
		ring.Thickness = 2
		ring.Transparency = 1
		ring.Parent = b
		local st = bind(b)
		b.MouseButton1Click:Connect(function()
			setAccentColor(c)
			playSound("rbxasset://sounds/switch.wav", 0.2, 1.15)
		end)
		items[i] = { b = b, ring = ring, st = st, cx = x0 + (i - 1) * (size + gap) + size / 2, c = c, s = newSpring(1), sel = newSpring(0) }
	end
	onUpdate(function()
		local a = cfg.accent
		for _, it in ipairs(items) do
			local hov, held = it.st.poll()
			local on = type(a) == "table" and a[1] == it.c[1] and a[2] == it.c[2] and a[3] == it.c[3]
			local sel = anim(it.sel, on and 1 or 0)
			local sc = stepSpring(it.s, held and 0.85 or (hov and 1.15 or (on and 1.05 or 1)), 16, 0.35)
			Place(it.b, it.cx, row.cy, size * sc, size * sc)
			it.ring.Transparency = 1 - sel
		end
	end)
end

local META = { gameName = "..." }
task.spawn(function()
	local ok, name = pcall(function() return game:GetService("MarketplaceService"):GetProductInfo(game.PlaceId).Name end)
	if ok and name then META.gameName = name end
end)

local function infoValue(token)
	if token == "$version" then return VERSION
	elseif token == "$player" then return "@" .. Players.LocalPlayer.Name
	elseif token == "$game" then return META.gameName
	elseif token == "$executor" then
		local ok, name = pcall(function() return identifyexecutor and identifyexecutor() end)
		return (ok and name) and tostring(name) or "unknown"
	end
	return token
end

function addInfo(row, token)
	local accent = token:sub(1, 1) == "!"
	local function value() return accent and token:sub(2) or infoValue(token) end
	local lab = Label(row.ctrl, value(), row.rightX, row.cy, 18.6, accent and COL.Accent or COL.ControlText, FONT.Semi, 1)
	if accent then useAccent(lab, "TextColor3") end
	onUpdate(function()
		local v = value()
		if lab.Text ~= v then lab.Text = v end
	end)
end
end

local unload
local ACTIONS = {
	unload  = function() if unload then unload() end end,
	load    = function() loadConfig(currentConfigName()) end,
	save    = function() saveConfig(currentConfigName()) end,
	delete  = function() deleteConfig(currentConfigName()) end,
	refresh = function() refreshConfigs() notify("Config list refreshed", "Config") end,
	create  = function(text) createConfig(text) end,
}
local function addButton(row, label, action)
	local ctrl = row.ctrl
	local w = measure(label, 18.6, "Semi") + 34
	local h = 34
	local btn = Instance.new("TextButton")
	btn.Text = ""
	btn.AutoButtonColor = false
	btn.BorderSizePixel = 0
	btn.BackgroundColor3 = COL.Control
	btn.AnchorPoint = Vector2.new(0.5, 0.5)
	btn.Position = UD(row.rightX - w / 2, row.cy)
	btn.Size = UD(w, h)
	btn.ClipsDescendants = true
	corner(btn, 999)
	btn.Parent = ctrl
	local st = bind(btn)

	local ripple = useAccent(Box(btn, 0, 0, 10, h, COL.Accent, 999), "BackgroundColor3")
	ripple.BackgroundTransparency = 1
	local lab = Label(btn, label, w / 2, h / 2, 18.6, COL.ControlText, FONT.Semi, 0.5)
	local hS, js = newSpring(0), newJelly()
	local rt, rx = 10, w / 2
	btn.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			rt = 0
			rx = (i.Position.X - btn.AbsolutePosition.X) / rootScale.Scale
		end
	end)
	btn.MouseButton1Click:Connect(function()
		playSound("rbxasset://sounds/switch.wav", 0.2, 1.1)
		local fn = action and ACTIONS[action]
		if fn then fn() end
	end)
	onUpdate(function()
		local hov, held = st.poll()
		local hv = anim(hS, hov and 1 or 0)
		local jx, jy = jelly(js, held, hov, 1)
		local cw, ch = w * jx, h * jy
		Place(btn, row.rightX - w / 2, row.cy, cw, ch)
		btn.BackgroundColor3 = COL.Control:Lerp(COL.ControlHov, hv)
		lab.Position = UD(cw / 2, ch / 2)
		lab.TextColor3 = COL.ControlText:Lerp(COL.Accent, hv)
		rt += dt
		local life = 0.6
		if rt < life then
			local k = rt / life
			local e = 1 - (1 - k) ^ 3
			local half = math.max(e * w, h / 2)
			local l, r = math.max(0, rx - half), math.min(w, rx + half)
			ripple.Position = UD(l, 0)
			ripple.Size = UD(math.max(r - l, 1), ch)
			ripple.BackgroundTransparency = 1 - 0.45 * (1 - k)
		else
			ripple.BackgroundTransparency = 1
		end
	end)
end

--==================================================================================================
-- page building / layout
--==================================================================================================
local rebuildPage, rebuildSubtabs

local function switchPage()
	pageTime = 0
	scrollTarget, scrollCur = 0, 0
end

do
local function buildPageOnce()
	closePopup()
	waiting = nil
	for _, s in ipairs(sections) do s.card:Destroy() end
	sections = {}
	pageUpdaters = {}
	local spec = PAGES[tab] and PAGES[tab][sub[tab]]
	if not spec then return end
	for _, secSpec in ipairs(spec) do
		local sec = newSection(secSpec.title)
		for _, r in ipairs(secSpec.rows) do
			local row = newRow(sec, r[2], r[3])
			local kind = r[1]
			if kind == "toggle" then addToggle(row, r[4])
			elseif kind == "combo" then addCombo(row, r[4], LISTS[r[5]], r[6])
			elseif kind == "key" then addKey(row, r[4])
			elseif kind == "slider" then addSlider(row, r[4], r[5], r[6], r[7])
			elseif kind == "button" then addButton(row, r[4], r[5])
			elseif kind == "input" then
				addInput(row, r[4], r[5], function(text)
					local fn = r[6] and ACTIONS[r[6]]
					if fn then fn(text) end
				end)
			elseif kind == "color" then addSwatches(row)
			elseif kind == "info" then addInfo(row, r[4]) end
		end
	end
end

local building, buildAgain = false, false
function rebuildPage()
	if building then buildAgain = true return end
	building = true
	repeat
		buildAgain = false
		local ok, err = pcall(buildPageOnce)
		if not ok then warn("[neko] page build error: " .. tostring(err)) end
	until not buildAgain
	building = false
end

local function buildSubtabsOnce()
	for _, e in ipairs(topbar.tabs) do e.gf:Destroy() e.label:Destroy() e.btn:Destroy() end
	topbar.tabs = {}
	local x = L.tabX
	for i, name in ipairs(SUBTABS[tab]) do
		local w = measure(name, 18.6, "Semi") + 36
		local e = { x = x, w = w, act = newSpring(0), gs = newSpring(0), tj = newJelly() }
		local gf = Box(win, x, 30, w, 46, COL.PillHover, 23)
		gf.AnchorPoint = Vector2.new(0.5, 0.5)
		gf.Position = UD(x + w / 2, 53)
		gf.BackgroundTransparency = 1
		e.gf = gf
		e.label = Label(win, name, x + w / 2, 53, 18.6, rgb(186, 190, 206), FONT.Semi, 0.5)
		e.btn = ClickArea(win, x, 30, w, 46)
		e.st = bind(e.btn)
		e.btn.MouseButton1Click:Connect(function()
			if sub[tab] ~= i then
				sub[tab] = i
				switchPage()
				rebuildPage()
			end
		end)
		topbar.tabs[i] = e
		x += w + 7.5
	end
end

local buildingTabs, buildTabsAgain = false, false
function rebuildSubtabs()
	if buildingTabs then buildTabsAgain = true return end
	buildingTabs = true
	repeat
		buildTabsAgain = false
		local ok, err = pcall(buildSubtabsOnce)
		if not ok then warn("[neko] tab build error: " .. tostring(err)) end
	until not buildTabsAgain
	buildingTabs = false
end
end

local function setTab(i)
	if tab == i then return end
	tab = i
	tabsTime = 0
	switchPage()
	nav.items[i].ic.x, nav.items[i].ic.v = 0.55, 0
	rebuildSubtabs()
	rebuildPage()
end
for i, it in ipairs(nav.items) do
	it.btn.MouseButton1Click:Connect(function() setTab(i) end)
end

local function layoutPage()
	local y = 22
	local rowIdx = 0
	local filtering = search ~= ""
	local canHover = open and not popup.open and mouseOver(scroll)
	for si, sec in ipairs(sections) do
		local vis = 0
		for _, row in ipairs(sec.rows) do
			row.visible = passFilter(row.title)
			if row.visible then vis += 1 end
		end
		if filtering and vis == 0 then
			sec.card.Visible = false
		else
			sec.card.Visible = true
			local st = pageTime - (si - 1) * 0.09
			local alpha = sat(st / 0.22)
			local rise = (1 - easeOutBack(st / 0.5)) * 20
			local hdrHov = sec.hs.poll()
			local openT = stepSpring(sec.openT, sec.open and 1 or 0, 13, 0.55)
			local hv = stepSpring(sec.hv, hdrHov and 1 or 0, 15, 0.55)
			local fullH = vis * ROW_H
			local h = 58
			if fullH > 0 then h = 58 + math.max(openT, -0.05) * (fullH - 4) end
			h = math.max(h, 24)
			sec.card.Position = UD(18, y + rise)
			sec.card.Size = UD(694, h)
			sec.card.BackgroundTransparency = bgState.a * 0.22
			sec.cover.BackgroundTransparency = alpha
			sec.cover.Visible = alpha < 0.999
			sec.titleL.Position = UD(24 + hv * 4, 32)
			sec.titleL.TextColor3 = COL.SecTitle:Lerp(COL.SecTitleHov, sat(hv))
			sec.chev.frame.Rotation = (1 - openT) * 180
			sec.chev.paint(rgb(184, 187, 198):Lerp(rgb(230, 232, 240), sat(hv)))
			sec.sepH.BackgroundTransparency = 1 - sat(openT)

			local vi = 0
			for _, row in ipairs(sec.rows) do
				if row.visible then
					row.group.Visible = openT > 0.02
					-- first appearance of the page: staggered intro; a row that shows up later (search) animates alone
					if row.wasVisible == false and pageTime > 0.8 then row.t0 = pageTime end
					row.wasVisible = true
					local rt = row.t0 and (pageTime - row.t0) or (pageTime - 0.06 - rowIdx * 0.035)
					rowIdx += 1
					local dx = (1 - easeOutBack(rt / 0.45)) * 28
					local a = sat(rt / 0.25) * sat(openT * 1.3)
					row.group.Position = UD(0, 45.5 + vi * ROW_H - (1 - sat(openT)) * 24)
					row.cover.BackgroundTransparency = a
					row.cover.Visible = a < 0.999
					local rh = canHover and openT > 0.5 and mouseOver(row.wash)
					local rv = stepSpring(row.hvS, rh and 1 or 0, 14, 0.65)
					row.wash.BackgroundTransparency = 1 - 0.0275 * sat(rv)
					row.texts.Position = UD(dx + rv * 3, 0)
					row.ctrl.Position = UD(dx, 0)
					row.sep.Visible = vi > 0
					vi += 1
				else
					row.group.Visible = false
					row.wasVisible = false
				end
			end
			y += h + 18
		end
	end
	canvasH = y + 4
	scroll.CanvasSize = UD(0, canvasH)
end

--==================================================================================================
-- per-frame updates for sidebar / top bar / search
--==================================================================================================
local function updateSidebar()
	do
		local hov, held = logo.st.poll()
		local jx, jy = jelly(logo.js, held, hov, 1.6)
		logo.update(gTime, jx, jy)
	end
	do
		local hov, held = avatar.st.poll()
		avatar.scale.Scale = stepSpring(avatar.s, held and 0.92 or (hov and 1.1 or 1), 15, 0.3)
	end

	local selY, vel = stepSpring(nav.sel, L.navY0 + (tab - 1) * L.navStep, 13, 0.5)
	local stretch = math.min(math.abs(vel) * 0.03, 24)
	local hh = 24.5 + stretch * 0.5
	local hw = (L.navW - math.min(math.abs(vel) * 0.02, 16)) * 0.5
	local heldActive = false
	for i, it in ipairs(nav.items) do
		local hov, held = it.st.poll()
		if held and tab == i then heldActive = true end
		local act = anim(it.act, tab == i and 1 or 0)
		local hover = stepSpring(it.hov, hov and 1 or 0, 15, 0.55)
		local icS = stepSpring(it.ic, held and 0.85 or (hov and 1.14 or 1), 16, 0.3)
		local ghost = stepSpring(it.ghostS, (hov and tab ~= i) and 1 or 0, 16, 0.6)
		local gjx, gjy = jelly(it.gj, held and tab ~= i, false, 0.7)

		it.ghost.Visible = ghost > 0.01
		if ghost > 0.01 then
			local gs = 0.9 + 0.1 * ghost
			Place(it.ghost, L.navCx, it.cy, L.navW * gs * gjx, 49 * gs * gjy)
			it.ghost.BackgroundTransparency = 1 - 0.55 * sat(ghost)
		end
		local c = COL.NavText:Lerp(rgb(236, 238, 246), sat(hover)):Lerp(COL.Accent, sat(act))
		paint(it.parts, c)
		it.iconScale.Scale = icS
		it.label.TextColor3 = c
		it.label.Position = UD(78 + hover * 4, it.cy)
	end
	local jx, jy = jelly(nav.selJ, heldActive, false, 0.8)
	Place(nav.pill, L.navCx, selY, hw * 2 * jx, hh * 2 * jy)
end

local function updateTopbar()
	local selL, selR = L.tabX, L.tabX + 80
	local heldActive = false
	for i, e in ipairs(topbar.tabs) do
		local isSel = sub[tab] == i
		if isSel then selL, selR = e.x, e.x + e.w end
		local hov, held = e.st.poll()
		if held and isSel then heldActive = true end
		local act = anim(e.act, isSel and 1 or 0)
		local ghost = stepSpring(e.gs, (hov and not isSel) and 1 or 0, 16, 0.55)
		local tjx, tjy = jelly(e.tj, held, hov, 1)

		e.gf.Visible = ghost > 0.01
		if ghost > 0.01 then
			local gs = 0.85 + 0.15 * ghost
			Place(e.gf, e.x + e.w / 2, 53, e.w * gs * tjx, 46 * gs * tjy)
			e.gf.BackgroundTransparency = 1 - sat(ghost)
		end
		local lt = tabsTime - (i - 1) * 0.06
		local la = sat(lt / 0.22)
		local ly = (1 - easeOutBack(lt / 0.45)) * 10
		e.label.Position = UD(e.x + e.w / 2, 53 + ly)
		e.label.TextTransparency = 1 - la
		e.label.TextColor3 = rgb(186, 190, 206):Lerp(rgb(210, 214, 230), sat(ghost)):Lerp(COL.Accent, sat(act))
	end
	local right = selL > topbar.L.x + 0.5
	local L = stepSpring(topbar.L, selL, right and 11 or 19, 0.6)
	local R = stepSpring(topbar.R, selR, right and 19 or 11, 0.6)
	if R - L < 30 then R = L + 30 end
	local jx, jy = jelly(topbar.pillJ, heldActive, false, 0.9)
	Place(topbar.pill, (L + R) / 2, 53, (R - L) * jx, 46 * jy)
end

local function updateSearch()
	local fx = stepSpring(sb.f, sb.focused and 1 or 0, 14, 0.5)
	local hov = sb.st.poll()
	local sh = anim(sb.h, hov and 1 or 0)
	local left = L.sbL - 24 * fx
	sb.bg.Position = UD(left, 31)
	sb.bg.Size = UD(L.sbR - left, 43)
	sb.click.Position = sb.bg.Position
	sb.click.Size = sb.bg.Size
	sb.bg.BackgroundColor3 = rgb(64, 69, 89):Lerp(rgb(72, 77, 98), math.max(sh, sat(fx)))
	sb.stroke.Transparency = 1 - 0.6 * sat(fx)
	local iS = stepSpring(sb.i, sb.focused and 1.12 or (hov and 1.06 or 1), 16, 0.3)
	sb.iconScale.Scale = iS
	sb.icon.Position = UD(left + 30, 52)
	paint(sb.parts, rgb(218, 222, 242):Lerp(COL.Accent, sat(fx)))
	sb.box.Position = UD(left + 54, 52.5)
	sb.box.Size = UD(L.sbR - 22 - (left + 54), 26)
end

sb.box:GetPropertyChangedSignal("Text"):Connect(function()
	search = sb.box.Text
	scrollTarget = 0 -- only the rows that newly appear animate (see layoutPage)
end)

local lastSet = 0
local function updateScroll()
	local maxY = math.max(0, canvasH - L.viewH)
	-- the ScrollingFrame scrolls natively (wheel / touch / drag); whatever it moved since last frame is
	-- turned into a smooth glide towards a target position
	local moved = scroll.CanvasPosition.Y - lastSet
	if math.abs(moved) >= 1 and not popup.open then scrollTarget += moved * 1.6 end
	scrollTarget = clamp(scrollTarget, 0, maxY)
	scrollCur = lerp(scrollCur, scrollTarget, sat(dt * 14))
	if math.abs(scrollCur - scrollTarget) < 0.5 then scrollCur = scrollTarget end
	lastSet = math.floor(scrollCur + 0.5)
	scroll.CanvasPosition = Vector2.new(0, lastSet)
	local fb = anim(fadeBS, scrollCur < maxY - 1 and 1 or 0, 10)
	local ft = anim(fadeTS, scrollCur > 1 and 1 or 0, 10)
	fadeBot.BackgroundTransparency = 1 - 0.9 * fb
	fadeTop.BackgroundTransparency = 1 - 0.9 * ft
end

--==================================================================================================
-- input: menu key + keybind listening
--==================================================================================================
UserInputService.InputBegan:Connect(function(input, gp)
	if waiting then
		local w = waiting
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			if not mouseOver(w.btn) then waiting = nil end -- click elsewhere cancels
			return
		end
		if input.KeyCode == Enum.KeyCode.Escape then
			w.set(nil)
			waiting = nil
			return
		end
		local name = inputName(input)
		if name then
			w.set(name)
			waiting = nil
		end
		return
	end
	if gp then return end
	local name = inputName(input)
	if name and name == cfg.menuKey then setOpen(not open) end
end)

--==================================================================================================
-- window open / close + main loop
--==================================================================================================
-- small pop-up with the neko icon that drops in whenever the menu is opened / closed
local toast = { t = 99, y = newSpring(-90), s = newSpring(0.7) }
do
	local f = Box(gui, 0, 0, 264, 56, COL.Panel, 28)
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Visible = false
	f.ZIndex = 50
	local st = Instance.new("UIStroke")
	st.Color = COL.TopBorder
	useAccent(st, "Color", "border")
	st.Thickness = 1.5
	st.Transparency = 0.25
	st.Parent = f
	local sc = Instance.new("UIScale")
	sc.Parent = f
	local ic = Center(f, 32, 28)
	local burst = Center(ic, 0, 0)
	for i = 0, 2 do
		local sq = Box(burst, 0, 0, 26, 26, rgb(243, 140, 182), 4)
		sq.AnchorPoint = Vector2.new(0.5, 0.5)
		sq.Rotation = i * 30
	end
	local pad = rgb(253, 208, 226)
	Circle(ic, 1, 3, 11, pad)
	Circle(ic, -6, -2, 5, pad)
	Circle(ic, -3, -6, 5, pad)
	Circle(ic, 3, -6, 5, pad)
	Circle(ic, 7, -2, 5, pad)
	toast.title = Label(f, "Neko", 64, 20, 19, COL.Accent, FONT.Semi)
	useAccent(toast.title, "TextColor3")
	toast.sub = Label(f, "Menu opened", 64, 40, 15, COL.TextDim, FONT.Medium)
	toast.f, toast.scale, toast.burst = f, sc, burst
	toast.ic = ic
	toast.img = Instance.new("ImageLabel")
	toast.img.BackgroundTransparency = 1
	toast.img.BorderSizePixel = 0
	toast.img.Size = UD(36, 36)
	toast.img.Position = UD(14, 10)
	toast.img.ScaleType = Enum.ScaleType.Crop
	toast.img.Visible = false
	corner(toast.img, 18)
	toast.img.Parent = f
end

local function showToast(text, title)
	toast.t = 0
	toast.title.Text = title or "Neko"
	toast.sub.Text = text
	toast.y.x, toast.y.v = -90, 0
	toast.s.x, toast.s.v = 0.7, 0
	toast.f.Visible = true
end

function notify(text, title)
	playSound("rbxasset://sounds/electronicpingshort.wav", 0.2, 1.1)
	showToast(text, title)
end

local function updateToast()
	if not toast.f.Visible then return end
	toast.t += dt
	local shown = toast.t < 1.9
	local y = stepSpring(toast.y, shown and 0 or -90, 14, 0.5)
	local sc = stepSpring(toast.s, shown and 1 or 0.7, 16, 0.45)
	toast.scale.Scale = math.max(sc, 0.01)
	toast.f.Position = UD(gui.AbsoluteSize.X / 2, 52 + y)
	toast.burst.Rotation = toast.t * 60
	if toast.t > 2.6 then toast.f.Visible = false end
end

-- floating icon: click = open / close the menu, drag = move it anywhere
local fab = { x = 24, y = 0, placed = false, press = nil, s = newSpring(1), hv = newSpring(0), act = newSpring(1) }

local function NekoIcon(parent, cx, cy, k)
	local ic = Center(parent, cx, cy)
	local burst = Center(ic, 0, 0)
	for i = 0, 2 do
		local sq = Box(burst, 0, 0, 26 * k, 26 * k, rgb(243, 140, 182), 4 * k)
		sq.AnchorPoint = Vector2.new(0.5, 0.5)
		sq.Rotation = i * 30
	end
	local pad = rgb(253, 208, 226)
	Circle(ic, 1 * k, 3 * k, 11 * k, pad)
	Circle(ic, -6 * k, -2 * k, 5 * k, pad)
	Circle(ic, -3 * k, -6 * k, 5 * k, pad)
	Circle(ic, 3 * k, -6 * k, 5 * k, pad)
	Circle(ic, 7 * k, -2 * k, 5 * k, pad)
	return burst
end

do
	local btn = Instance.new("TextButton")
	btn.Name = "NekoToggle"
	btn.Text = ""
	btn.AutoButtonColor = false
	btn.BorderSizePixel = 0
	btn.BackgroundColor3 = COL.Panel
	btn.AnchorPoint = Vector2.new(0.5, 0.5)
	btn.Size = UD(56, 56)
	btn.ZIndex = 60
	corner(btn, 28)
	btn.Parent = gui
	local st = Instance.new("UIStroke")
	st.Color = COL.Accent
	st.Thickness = 2
	st.Parent = btn
	useAccent(st, "Color")
	local sc = Instance.new("UIScale")
	sc.Parent = btn
	fab.burst = NekoIcon(btn, 28, 28, 1.15)
	fab.img = Instance.new("ImageLabel")
	fab.img.BackgroundTransparency = 1
	fab.img.BorderSizePixel = 0
	fab.img.Size = UD(46, 46)
	fab.img.Position = UD(5, 5)
	fab.img.ScaleType = Enum.ScaleType.Crop
	fab.img.Visible = false
	corner(fab.img, 23)
	fab.img.Parent = btn
	fab.btn, fab.stroke, fab.scale = btn, st, sc
	fab.st = bind(btn)
	setTip(btn, "Open / close the menu  ·  drag to move", 2)

	btn.InputBegan:Connect(function(i)
		if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
			fab.press = { start = i.Position, ox = fab.x, oy = fab.y, moved = false }
		end
	end)
	UserInputService.InputChanged:Connect(function(i)
		local pr = fab.press
		if pr and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
			local d = i.Position - pr.start
			if pr.moved or d.Magnitude > 6 then
				pr.moved = true
				fab.x, fab.y = pr.ox + d.X, pr.oy + d.Y
			end
		end
	end)
	UserInputService.InputEnded:Connect(function(i)
		local pr = fab.press
		if pr and (i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch) then
			fab.press = nil
			if not pr.moved then setOpen(not open) end
		end
	end)
end

local function updateFab()
	local vp = gui.AbsoluteSize
	if vp.X <= 0 then return end
	if not fab.placed then
		fab.y = math.floor(vp.Y * 0.5 - 28)
		fab.placed = true
	end
	fab.x = clamp(fab.x, 4, vp.X - 60)
	fab.y = clamp(fab.y, 4, vp.Y - 60)
	local hov, held = fab.st.poll()
	local dragged = fab.press ~= nil and fab.press.moved
	local hv = anim(fab.hv, (hov or dragged) and 1 or 0)
	fab.scale.Scale = stepSpring(fab.s, dragged and 1.12 or (held and 0.9 or (hov and 1.1 or 1)), 16, 0.35) * (IS_TOUCH and 1.25 or 1)
	fab.btn.Position = UD(fab.x + 28, fab.y + 28)
	local on = anim(fab.act, open and 1 or 0, 10)
	fab.btn.BackgroundColor3 = COL.Panel:Lerp(rgb(52, 56, 74), hv)
	fab.stroke.Transparency = 0.6 * (1 - on)
	fab.burst.Rotation = gTime * (open and 40 or 12)
end

ACTIONS.resetpos = function()
	dragOff = Vector2.new(0, 0)
	fab.x, fab.placed = 24, false
	notify("Menu and icon moved back", "Position")
end

-- images from Roblox ids (or workspace files): menu background + floating icon / pop-up icon
local updateImages
do
	local function resolveImage(str)
		str = tostring(str or "")
		str = str:gsub("^%s+", "")
		str = str:gsub("%s+$", "")
		if str == "" then return nil, nil end
		if str:match("^%d+$") then return "rbxassetid://" .. str, str end
		if str:match("^rbxassetid://") or str:match("^rbxasset://") or str:match("^rbxthumb://") then
			return str, str:match("(%d+)$")
		end
		local lib = str:match("roblox%.com/.-(%d+)")
		if lib then return "rbxassetid://" .. lib, lib end
		if isfile and getcustomasset and isfile(str) then
			local ok, asset = pcall(getcustomasset, str)
			if ok and asset then return asset, nil end
		end
		return nil, nil
	end

	-- decal ids do not always load as images: if the image has not loaded after a few seconds use its thumbnail
	local function setImage(img, str)
		local url, id = resolveImage(str)
		if not url then
			img.Visible = false
			return false
		end
		img.Image = url
		img.Visible = true
		if id then
			task.delay(4, function()
				if img.Parent and img.Image == url and not img.IsLoaded then
					img.Image = "rbxthumb://type=Asset&id=" .. id .. "&w=768&h=432"
				end
			end)
		end
		return true
	end

	local applied = { bg = nil, icon = nil }
	local lastA

	function updateImages()
		if applied.bg ~= cfg.bgImage then
			applied.bg = cfg.bgImage
			setImage(bgState.img, cfg.bgImage)
		end
		if applied.icon ~= cfg.iconImage then
			applied.icon = cfg.iconImage
			local on = setImage(fab.img, cfg.iconImage)
			fab.burst.Parent.Visible = not on
			setImage(toast.img, cfg.iconImage)
			toast.ic.Visible = not on
		end
		bgState.img.ImageTransparency = 1 - clamp(cfg.bgOpacity, 0, 1)
		bgState.a = lerp(bgState.a, bgState.img.Visible and 1 or 0, sat(dt * 6))
		if lastA ~= bgState.a then
			lastA = bgState.a
			for _, pnl in ipairs(bgState.panels) do pnl.BackgroundTransparency = 0.28 * bgState.a end
		end
	end
end

-- christmas snow: inside the menu or over the whole screen
local updateSnow
do
	local MAX = 140
	local rng = Random.new()
	local layerMenu = Instance.new("Frame")
	layerMenu.Name = "Snow"
	layerMenu.BackgroundTransparency = 1
	layerMenu.BorderSizePixel = 0
	layerMenu.Size = UDim2.fromOffset(WIN_W, WIN_H)
	layerMenu.ClipsDescendants = true
	layerMenu.ZIndex = 30
	layerMenu.Parent = win
	local layerScreen = Instance.new("Frame")
	layerScreen.Name = "SnowScreen"
	layerScreen.BackgroundTransparency = 1
	layerScreen.BorderSizePixel = 0
	layerScreen.Size = UDim2.fromScale(1, 1)
	layerScreen.ClipsDescendants = true
	layerScreen.ZIndex = 2
	layerScreen.Parent = gui

	local flakes = {}
	for i = 1, MAX do
		local d = 2 + rng:NextInteger(0, 2) + (rng:NextNumber() < 0.15 and 2 or 0)
		local f = Instance.new("Frame")
		f.BorderSizePixel = 0
		f.BackgroundColor3 = Color3.fromRGB(240, 247, 255)
		f.BackgroundTransparency = 0.12 + rng:NextNumber() * 0.45
		f.Size = UDim2.fromOffset(d, d)
		f.Visible = false
		corner(f, 99)
		f.Parent = layerMenu
		flakes[i] = {
			f = f, x = rng:NextNumber(), y = rng:NextNumber(),
			sp = 22 + rng:NextNumber() * 36 + d * 6, sway = 6 + rng:NextNumber() * 16,
			ph = rng:NextNumber() * 6.28, fr = 0.5 + rng:NextNumber() * 1.2,
		}
	end

	local mountedOn
	function updateSnow()
		local mode = cfg.snowMode
		local count = 0
		if mode ~= 1 then
			count = math.floor(clamp(cfg.snowAmount, 0, MAX) * (IS_TOUCH and 0.6 or 1))
			if mode == 2 and not open then count = 0 end
		end
		local layer = mode == 3 and layerScreen or layerMenu
		if mountedOn ~= layer then
			mountedOn = layer
			for _, fl in ipairs(flakes) do fl.f.Parent = layer end
		end
		local W, H = WIN_W, WIN_H
		if mode == 3 then
			local vp = gui.AbsoluteSize
			W, H = vp.X, vp.Y
		end
		for i, fl in ipairs(flakes) do
			if i > count then
				if fl.f.Visible then fl.f.Visible = false end
			else
				fl.f.Visible = true
				fl.y += fl.sp * dt / H
				if fl.y > 1.02 then
					fl.y = -0.02
					fl.x = rng:NextNumber()
				end
				fl.f.Position = UDim2.fromOffset(fl.x * W + math.sin(gTime * fl.fr + fl.ph) * fl.sway, fl.y * H)
			end
		end
	end
end

local updateOverlays, updateTip
do
-- watermark + keybind list (they stay on screen while the menu is closed)
local overlay = { fps = 60, ttW = 0, ttK = 0 }
local function overlayFrame(name)
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundColor3 = COL.Panel
	f.BorderSizePixel = 0
	f.AnchorPoint = Vector2.new(1, 0)
	f.AutomaticSize = Enum.AutomaticSize.XY
	f.ZIndex = 40
	f.Visible = false
	corner(f, 14)
	local st = Instance.new("UIStroke")
	st.Color = COL.TopBorder
	st.Thickness = 1.5
	st.Transparency = 0.35
	st.Parent = f
	useAccent(st, "Color", "border")
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 14), UDim.new(0, 14)
	pad.PaddingTop, pad.PaddingBottom = UDim.new(0, 8), UDim.new(0, 8)
	pad.Parent = f
	f.Parent = gui
	return f
end
local function overlayLabel(parent, order)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.BorderSizePixel = 0
	l.AutomaticSize = Enum.AutomaticSize.XY
	l.Size = UDim2.fromOffset(0, 0)
	l.FontFace = FONT.Semi
	l.TextSize = px(16)
	l.TextColor3 = COL.ControlText
	l.RichText = true
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.LayoutOrder = order or 0
	l.Parent = parent
	return l
end
overlay.wm = overlayFrame("Watermark")
overlay.wmL = overlayLabel(overlay.wm)
overlay.kb = overlayFrame("Keybinds")
do
	local lay = Instance.new("UIListLayout")
	lay.SortOrder = Enum.SortOrder.LayoutOrder
	lay.Padding = UDim.new(0, 4)
	lay.Parent = overlay.kb
	overlay.kbHead = overlayLabel(overlay.kb, 0)
	overlay.kbRows = {}
	for i = 1, 4 do overlay.kbRows[i] = overlayLabel(overlay.kb, i) end
end

local KB_ENTRIES = {
	{ "Aimbot", "aimKey", "aimEnabled", "keyMode" },
	{ "Silent Aim", "silentKey", "silentEnabled" },
	{ "Triggerbot", "trigKey", "trigEnabled", "trigMode" },
	{ "Noclip", "noclipKey", "noclip" },
}
local DIGIT_NAMES = {}
for kcName, d in pairs(DIGITS) do DIGIT_NAMES[d] = kcName end

local function keyDown(name)
	if name == "Mouse 2" then return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) end
	if name == "Mouse 3" then return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton3) end
	local ok, res = pcall(function() return UserInputService:IsKeyDown(Enum.KeyCode[DIGIT_NAMES[name] or name]) end)
	return ok and res
end

function updateOverlays()
	local vp = gui.AbsoluteSize
	overlay.fps = lerp(overlay.fps, 1 / math.max(dt, 1e-3), 0.05)
	overlay.ttW += dt
	overlay.ttK += dt
	local y = 16

	overlay.wm.Visible = cfg.watermark
	if cfg.watermark then
		if overlay.ttW > 0.25 then
			overlay.ttW = 0
			local ping = 0
			pcall(function() ping = StatsService.Network.ServerStatsItem["Data Ping"]:GetValue() end)
			overlay.wmL.Text = string.format('<font color="#%s">neko</font>  |  %s  |  %d fps  |  %d ms',
				COL.Accent:ToHex(), Players.LocalPlayer.Name, math.floor(overlay.fps + 0.5), math.floor(ping + 0.5))
		end
		overlay.wm.Position = UD(vp.X - 16, y)
		y += overlay.wm.AbsoluteSize.Y + 8
	end

	overlay.kb.Visible = cfg.keybindList
	if cfg.keybindList then
		if overlay.ttK > 0.1 then
			overlay.ttK = 0
			local hex = COL.Accent:ToHex()
			overlay.kbHead.Text = '<font color="#' .. hex .. '">Keybinds</font>'
			for i, e in ipairs(KB_ENTRIES) do
				local lab = overlay.kbRows[i]
				local key = cfg[e[2]]
				if key and cfg[e[3]] then
					local mode = e[4] and LISTS.KeyModes[cfg[e[4]]] or "Toggle"
					local active = mode == "Always" or keyDown(key)
					lab.Text = string.format('<font color="#%s">%s</font>  <font color="#8a8e9e">[%s]  %s</font>',
						active and hex or "d6d8e4", e[1], key, mode)
					lab.Visible = true
				else
					lab.Visible = false
				end
			end
		end
		overlay.kb.Position = UD(vp.X - 16, y)
	end
end

-- tooltips
local tipUI = { a = newSpring(0), obj = nil, t = 0 }
do
	local f = Instance.new("Frame")
	f.BackgroundColor3 = COL.PopupBg
	f.BorderSizePixel = 0
	f.AutomaticSize = Enum.AutomaticSize.XY
	f.ZIndex = 90
	f.Visible = false
	corner(f, 10)
	local st = Instance.new("UIStroke")
	st.Color = rgb(58, 62, 78)
	st.Thickness = 1
	st.Parent = f
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 10), UDim.new(0, 10)
	pad.PaddingTop, pad.PaddingBottom = UDim.new(0, 6), UDim.new(0, 6)
	pad.Parent = f
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.BorderSizePixel = 0
	l.AutomaticSize = Enum.AutomaticSize.XY
	l.Size = UDim2.fromOffset(0, 0)
	l.FontFace = FONT.Medium
	l.TextSize = px(15)
	l.TextColor3 = COL.Text
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.Parent = f
	f.Parent = gui
	tipUI.f, tipUI.l, tipUI.st = f, l, st
end

local function isShown(obj)
	local o = obj
	while o and o ~= gui do
		if o:IsA("GuiObject") and not o.Visible then return false end
		o = o.Parent
	end
	return true
end

function updateTip()
	local best
	if not IS_TOUCH and not popup.open and not fab.press and not dragging then
		for i = #tips, 1, -1 do
			local tp = tips[i]
			if not tp.obj:IsDescendantOf(game) then
				table.remove(tips, i)
			elseif (open or tp.prio >= 2) and mouseOver(tp.obj) and isShown(tp.obj) and (not best or tp.prio > best.prio) then
				best = tp
			end
		end
	end
	if best and best.obj == tipUI.obj then
		tipUI.t += dt
	else
		tipUI.obj, tipUI.t = best and best.obj or nil, 0
		if best then tipUI.l.Text = best.text end
	end
	local a = anim(tipUI.a, (best and tipUI.t > 0.45) and 1 or 0, 14)
	tipUI.f.Visible = a > 0.01
	if a > 0.01 then
		local vp = gui.AbsoluteSize
		local m = UserInputService:GetMouseLocation()
		local sz = tipUI.f.AbsoluteSize
		tipUI.f.Position = UD(clamp(m.X + 16, 4, vp.X - sz.X - 4), clamp(m.Y + 22, 4, vp.Y - sz.Y - 4))
		tipUI.f.BackgroundTransparency = 1 - a
		tipUI.l.TextTransparency = 1 - a
		tipUI.st.Transparency = 1 - a
	end
end
end

local popX, popY, fade = newSpring(0), newSpring(0), 0
local wasOpen = false

function setOpen(v)
	if v ~= open then
		showToast((v and "Menu opened" or "Menu closed") .. "  ·  " .. tostring(cfg.menuKey))
		playSound("rbxasset://sounds/switch.wav", 0.2, v and 1.2 or 0.85)
	end
	open = v
end

local conn
function unload()
	if conn then conn:Disconnect() end
	gui:Destroy()
end

local function fitScale()
	local vp = gui.AbsoluteSize
	if vp.X <= 0 or vp.Y <= 0 then return 1 end
	return math.min(1, (vp.X - 30) / WIN_W, (vp.Y - 30) / WIN_H)
end

print("[neko] interface built, loading the first page...")
-- build the first page (some of these measure text, so they may yield briefly)
do
	preloadChars("0123456789.% -msphx", 17.5, "Medium")
	task.spawn(function() -- letters for the key labels: loaded in the background, not needed to show the menu
		preloadChars("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 ", 18.6, "Semi")
	end)
	-- a failing config / preference file must never stop the menu from appearing
	local ok, err = pcall(function()
		refreshConfigs()
		loadPrefs()
		if cfg.autoload then loadConfig(currentConfigName(), true) end
		watchAccent()
	end)
	if not ok then warn("[neko] startup (configs / prefs): " .. tostring(err)) end
	rebuildSubtabs()
	rebuildPage()
	print("[neko] menu ready (" .. VERSION .. ") - press " .. tostring(cfg.menuKey) .. " or tap the floating icon")

	-- missing Lucide icons are downloaded in the background (they are used from the next launch on)
	task.spawn(function()
		if not (isfile and writefile) then return end
		pcall(function()
			if isfolder and makefolder then
				if not isfolder("neko") then makefolder("neko") end
				if not isfolder("neko/icons") then makefolder("neko/icons") end
			end
		end)
		local bases = { "https://unpkg.com/lucide-static@0.525.0/icons/", "https://cdn.jsdelivr.net/npm/lucide-static@0.525.0/icons/" }
		for _, name in ipairs({ "locate-fixed", "eye-off", "menu", "search" }) do
			local path = "neko/icons/" .. name .. ".svg"
			if not isfile(path) then
				for _, base in ipairs(bases) do
					local body = httpGet(base .. name .. ".svg", 8)
					if type(body) == "string" and body:find("<svg", 1, true) then
						pcall(writefile, path, body)
						break
					end
				end
			end
		end
	end)
end

-- swaps every label to Comfortaa once the background download has finished
local function applyFonts()
	if FONT.family == FONT.applied then return end
	FONT.applied = FONT.family
	for _, o in ipairs(gui:GetDescendants()) do
		if o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox") then
			o.FontFace = Font.new(FONT.family, o.FontFace.Weight)
		end
	end
end

showToast("Menu opened  ·  " .. tostring(cfg.menuKey))

local reported = {}
local function safe(name, fn)
	local ok, err = pcall(fn)
	if not ok and not reported[name .. tostring(err)] then
		reported[name .. tostring(err)] = true
		warn("[neko] " .. name .. " error: " .. tostring(err))
	end
end

conn = RunService.RenderStepped:Connect(function(rawDt)
	dt = math.min(rawDt, 1 / 20)
	gTime += dt
	pageTime += dt
	tabsTime += dt
	safe("toast", updateToast)
	safe("fab", updateFab)
	safe("images", updateImages)
	safe("snow", updateSnow)
	safe("overlays", updateOverlays)
	safe("tip", updateTip)
	safe("accent", watchAccent)
	safe("fonts", applyFonts)
	safe("persist", watchPersist)

	-- pop in / out: x and y wobble on separate springs; closing is critically damped
	stepSpring(popX, open and 1 or 0, open and 14 or 20, open and 0.4 or 1)
	stepSpring(popY, open and 1 or 0, open and 11 or 20, open and 0.36 or 1)
	fade = lerp(fade, open and 1 or 0, sat(dt * (open and 12 or 16)))
	if open and not wasOpen then
		pageTime, tabsTime = 0, 0
		holder.Visible = true
	end
	if not open and wasOpen then
		closePopup()
		waiting = nil
	end
	wasOpen = open
	if not open and fade < 0.01 then
		fade, popX.x, popX.v, popY.x, popY.v = 0, 0, 0, 0, 0
		holder.Visible = false
		return
	end
	local pop = 0.86 + 0.14 * (popX.x + popY.x) / 2
	local sc = fitScale() * SCALE_VALUES[cfg.uiScale] * (cfg.sizeMul or 1) * pop
	rootScale.Scale = sc
	local vp = gui.AbsoluteSize
	holder.Position = UD(vp.X / 2 + dragOff.X - WIN_W * sc / 2, vp.Y / 2 + dragOff.Y - WIN_H * sc / 2)
	local settled = open and fade > 0.995
		and math.abs(popX.x - 1) < 0.002 and math.abs(popY.x - 1) < 0.002
		and math.abs(popX.v) < 0.01 and math.abs(popY.v) < 0.01
	if settled then
		if win.Parent ~= holder then win.Parent = holder end
		canvas.GroupTransparency = 0
	else
		if win.Parent ~= canvas then win.Parent = canvas end
		canvas.GroupTransparency = 1 - sat(fade)
	end

	-- drifting highlight along the pink rim
	local cx = (math.fmod(gTime * 0.16, 1.5) - 0.25) * WIN_W
	glow.Position = UD(cx - 140 - 14, 0)

	safe("sidebar", updateSidebar)
	safe("topbar", updateTopbar)
	safe("search", updateSearch)
	safe("layout", layoutPage)
	for _, f in ipairs(pageUpdaters) do
		local ok, err = pcall(f)
		if not ok and not reported[err] then
			reported[err] = true
			warn("[neko] widget error: " .. tostring(err))
		end
	end
	safe("scroll", updateScroll)
	safe("popup", updatePopup)
end)
