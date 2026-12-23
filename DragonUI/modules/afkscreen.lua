-- MediEvil: AFK screen. While you're away the interface hides, the camera slowly circles your character, and two strips
-- in the window style (tracker and chat title bars, Blue or class colour) show the date, the time and who you are, with a
-- random fact from your statistics in between. Ideas from ElvUI's and BenikUI's AFK modes, written from scratch.
-- Any key or click brings the interface back and clears AFK; so does combat or anything that needs an answer.
-- There is no logout countdown on purpose: the server refuses idle logouts (PreventAFKLogout = 2).

local addon = select(2, ...)
if not addon then return end

local _G = _G
local UIParent = UIParent
local CreateFrame = CreateFrame
local InCombatLockdown = InCombatLockdown
local UnitIsAFK = UnitIsAFK
local GetTime = GetTime
local floor, min, random = math.floor, math.min, math.random
local format = string.format

local AFKModule = { initialized = false, applied = false }

if addon.RegisterModule then
    addon:RegisterModule("afkscreen", AFKModule,
        "AFK Screen",
        "Hides the interface while you are away and shows your character with the time and random statistics",
        { lifecyclePrefix = "AFKScreen" })
end

local CAMERA_SPEED = 0.035
local STRIP_TOP, STRIP_BOTTOM = 40, 64
local SLIDE_TIME = 0.5
local FACT_TIME, FACT_FADE = 9, 1
-- The Enter that sent /afk, or a last mouse twitch, must not close the screen at once
local GRACE = 0.7

-- Close enough to be the subject of the picture; on a mount it needs more room
local ZOOM_DISTANCE, ZOOM_MOUNTED = 6, 11
local ZOOM_IN_TIME, ZOOM_OUT_TIME = 3, 0.6

-- Statistics that read well on their own, with the smallest number worth telling (default MIN_FACT; answers that
-- aren't plain numbers, such as gold or a favourite food, always count). The best stories come up more often.
local MIN_FACT = 10
local BEST_FACTS = {
    { 60, 1 }, { 107, 50 }, { 112, 1 }, { 114, 1 }, { 115, 1 }, { 333 }, { 334 }, { 349 }, { 1042, 1 }, { 1047, 1 },
    { 1197, 50 }, { 1336 }, { 1518 }, { 1776 },
}
local MORE_FACTS = {
    { 97 }, { 98 }, { 319, 1 }, { 320, 1 }, { 326 }, { 328 }, { 329 }, { 332 }, { 338, 5 }, { 339, 5 }, { 342 },
    { 344 }, { 345 }, { 346 }, { 347 }, { 353 }, { 588 }, { 811 }, { 812 }, { 837 }, { 839 }, { 840 }, { 919 },
    { 932 }, { 933 }, { 934 }, { 1045, 1 }, { 1065, 1 }, { 1066, 1 }, { 1339 }, { 1487, 50 }, { 1519, 75 },
    { 1525 }, { 1774, 5 }, { 2277 },
}

local IGNORED_KEYS = {
    LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true, UNKNOWN = true,
}

-- Things that need an answer: their windows live on the hidden interface
local INTERRUPTS = {
    "PLAYER_REGEN_DISABLED", "PLAYER_DEAD", "PLAYER_LEAVING_WORLD", "PLAYER_LOGOUT", "LFG_PROPOSAL_SHOW", "READY_CHECK",
    "PARTY_INVITE_REQUEST", "CONFIRM_SUMMON", "DUEL_REQUESTED", "TRADE_SHOW", "GUILD_INVITE_REQUEST",
    "RESURRECT_REQUEST", "CINEMATIC_START", "PLAY_MOVIE",
}

local CHAT_EVENTS = { "CHAT_MSG_WHISPER", "CHAT_MSG_BN_WHISPER", "CHAT_MSG_GUILD", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER" }

-- Shared with flight mode (screenstrips.lua)
local Strips = addon.ScreenStrips
local WindowColors, CreateStrip, ColorStrip, PlaceStrip = Strips.WindowColors, Strips.CreateStrip, Strips.ColorStrip, Strips.PlaceStrip
local CreateFade, ColorFade, CreateText = Strips.CreateFade, Strips.ColorFade, Strips.CreateText
local TITLE_FONT = Strips.TITLE_FONT
local GOLD_R, GOLD_G, GOLD_B = unpack(Strips.GOLD)
local QUIET_R, QUIET_G, QUIET_B = unpack(Strips.QUIET)

local screen, watcher
local active, dismissed, hidUI = false, false, false
local openedAt, factAge, lastFact = 0, 0, nil
local savedZoom

local function IsModuleEnabled()
    return not addon.IsModuleEnabled or addon:IsModuleEnabled("afkscreen")
end

-- ============================================================================
-- THE SCREEN
-- ============================================================================

local function UpdateTexts()
    screen.date:SetText(date("%A, %B ") .. tonumber(date("%d")))
    screen.clock:SetText(Strips.ClockText())
    screen.zone:SetText(GetRealZoneText() or "")

    local away = floor(GetTime() - openedAt)
    if away >= 3600 then
        screen.away:SetFormattedText("%d:%02d:%02d", floor(away / 3600), floor(away / 60) % 60, away % 60)
    else
        screen.away:SetFormattedText("%d:%02d", floor(away / 60), away % 60)
    end
end

local function UpdateCharacter()
    local _, class = UnitClass("player")
    local color = class and RAID_CLASS_COLORS[class] or NORMAL_FONT_COLOR
    screen.name:SetText(UnitName("player"))
    screen.name:SetTextColor(color.r, color.g, color.b)

    local level = UnitLevel("player")
    screen.info:SetFormattedText("Level %d %s %s", level, UnitRace("player") or "", UnitClass("player") or "")

    local guild, rank = GetGuildInfo("player")
    screen.guild:SetText(guild or "")
    screen.rank:SetText(guild and rank or "")

    local maxXP = UnitXPMax("player") or 0
    if level < MAX_PLAYER_LEVEL_TABLE[GetAccountExpansionLevel()] and maxXP > 0 then
        screen.awayLabel:SetFormattedText("Away   |   %d%% to level %d", math.ceil((maxXP - UnitXP("player")) / maxXP * 100), level + 1)
    else
        screen.awayLabel:SetText("Away")
    end
end

-- From a random place in the list, the first statistic with something to tell
local function ShowFactFrom(facts)
    local start = random(#facts)
    for i = 0, #facts - 1 do
        local fact = facts[(start + i - 1) % #facts + 1]
        local id = fact[1]
        if id ~= lastFact then
            local _, name = GetAchievementInfo(id)
            local value = name and GetStatistic(id)
            if value and value ~= "" and value ~= "0" and value ~= "--" then
                -- "Most" statistics answer "2 (Beasts)": the count goes by the same minimum, and the name reads first
                local count, what = value:match("^(%d+) %((.+)%)$")
                local number = tonumber(count or value)
                if what then value = format("%s (%s)", what, count) end
                if not number or number >= (fact[2] or MIN_FACT) then
                    lastFact = id
                    screen.factName:SetText(name)
                    screen.factValue:SetText(value)
                    screen.fact:Show()
                    return true
                end
            end
        end
    end
end

local function NextFact()
    local first, second = BEST_FACTS, MORE_FACTS
    if random() > 0.65 then first, second = second, first end
    if not (ShowFactFrom(first) or ShowFactFrom(second)) and not lastFact then
        -- A brand new character has nothing to tell yet
        screen.fact:Hide()
    end
end

-- ============================================================================
-- THE PICTURE
-- ============================================================================

-- GetCameraZoom and SetCameraZoom are our client's own; without them the camera keeps its distance
local function ZoomCloser()
    if not (GetCameraZoom and SetCameraZoom) then return end
    local distance = GetCameraZoom()
    local target = IsMounted() and ZOOM_MOUNTED or ZOOM_DISTANCE
    if distance and distance > target then
        savedZoom = distance
        SetCameraZoom(target, ZOOM_IN_TIME)
    end
end

local function RestoreZoom()
    if not savedZoom then return end
    SetCameraZoom(savedZoom, ZOOM_OUT_TIME)
    savedZoom = nil
end

local function OnUpdate(_, elapsed)
    local age = GetTime() - openedAt
    if age < SLIDE_TIME + 0.1 then
        local left = 1 - min(age / SLIDE_TIME, 1)
        PlaceStrip(screen.top, left * left)
        PlaceStrip(screen.bottom, left * left)
    end

    screen.tick = (screen.tick or 0) + elapsed
    if screen.tick >= 0.5 then
        screen.tick = 0
        UpdateTexts()
    end

    factAge = factAge + elapsed
    if factAge >= FACT_TIME then
        factAge = 0
        NextFact()
    end
    screen.fact:SetAlpha(min(factAge / FACT_FADE, (FACT_TIME - factAge) / FACT_FADE, 1))
end

local Close

-- You're back: bring the interface up and clear AFK (an empty AFK message toggles it off)
local function OnInput()
    if GetTime() - openedAt < GRACE then return end
    Close()
    dismissed = true
    if UnitIsAFK("player") then SendChatMessage("", "AFK") end
end

local function OnKeyDown(_, key)
    if IGNORED_KEYS[key] then return end
    if GetBindingAction(key) == "SCREENSHOT" then
        Screenshot()
        return
    end
    OnInput()
end

local function OnChat(self, event, message, sender)
    local kind = event:sub(10)
    local info = ChatTypeInfo[kind] or ChatTypeInfo.SAY
    self:AddMessage(format("%s  %s: %s", date("%H:%M"), sender or "", message or ""), info.r, info.g, info.b)
end

local function BuildScreen()
    -- No parent, so it stays up while the interface is hidden
    screen = CreateFrame("Frame", "DragonUIAFKScreen")
    screen:SetAllPoints(UIParent)
    screen:SetFrameStrata("FULLSCREEN")
    screen:EnableKeyboard(true)
    screen:EnableMouse(true)
    screen:Hide()

    screen.top = CreateStrip(screen, "TOP", STRIP_TOP)
    screen.date = CreateText(screen.top, 16, "LEFT", 24, 0)
    screen.date:SetTextColor(QUIET_R, QUIET_G, QUIET_B)
    screen.zone = CreateText(screen.top, 22, "CENTER", 0, 0, TITLE_FONT)
    screen.zone:SetTextColor(GOLD_R, GOLD_G, GOLD_B)
    screen.clock = CreateText(screen.top, 16, "RIGHT", -24, 0)

    screen.bottom = CreateStrip(screen, "BOTTOM", STRIP_BOTTOM)
    -- Three columns, each a headline over a quiet line, so they always sit level
    screen.name = CreateText(screen.bottom, 20, "LEFT", 24, 10)
    screen.info = CreateText(screen.bottom, 13, "LEFT", 24, -15)
    screen.guild = CreateText(screen.bottom, 20, "CENTER", 0, 10, TITLE_FONT)
    screen.guild:SetTextColor(GOLD_R, GOLD_G, GOLD_B)
    screen.rank = CreateText(screen.bottom, 13, "CENTER", 0, -15)
    screen.away = CreateText(screen.bottom, 22, "RIGHT", -24, 10)
    screen.awayLabel = CreateText(screen.bottom, 13, "RIGHT", -24, -15)
    for _, text in ipairs({ screen.info, screen.rank, screen.awayLabel }) do
        text:SetTextColor(QUIET_R, QUIET_G, QUIET_B)
    end

    screen.fact = CreateFrame("Frame", nil, screen)
    screen.fact:SetWidth(440)
    screen.fact:SetHeight(76)
    screen.fact:SetPoint("BOTTOM", screen, "BOTTOM", 0, STRIP_BOTTOM + 24)
    -- A dark band behind it with a line above and below, all fading out to the sides
    local fact = screen.fact
    fact.bgLeft, fact.bgRight = CreateFade(fact, "BACKGROUND")
    fact.bgLeft:SetPoint("TOPLEFT")
    fact.bgLeft:SetPoint("BOTTOMRIGHT", fact, "BOTTOM")
    fact.bgRight:SetPoint("TOPRIGHT")
    fact.bgRight:SetPoint("BOTTOMLEFT", fact, "BOTTOM")
    fact.lines = {}
    for _, edge in ipairs({ "TOP", "BOTTOM" }) do
        local left, right = CreateFade(fact, "ARTWORK")
        left:SetHeight(2)
        left:SetPoint(edge .. "LEFT")
        left:SetPoint(edge .. "RIGHT", fact, edge)
        right:SetHeight(2)
        right:SetPoint(edge .. "RIGHT")
        right:SetPoint(edge .. "LEFT", fact, edge)
        fact.lines[#fact.lines + 1] = { left, right }
    end
    screen.factName = CreateText(fact, 15, "TOP", 0, -12)
    screen.factName:SetTextColor(QUIET_R, QUIET_G, QUIET_B)
    screen.factValue = CreateText(fact, 28, "TOP", 0, -34, TITLE_FONT)
    screen.factValue:SetTextColor(GOLD_R, GOLD_G, GOLD_B)

    -- Whispers, guild and party chat that come in while you're away
    local chat = CreateFrame("ScrollingMessageFrame", nil, screen)
    chat:SetHeight(180)
    chat:SetPoint("BOTTOMLEFT", screen, "BOTTOMLEFT", 24, STRIP_BOTTOM + 24)
    chat:SetPoint("BOTTOMRIGHT", screen.fact, "BOTTOMLEFT", -16, 0)
    chat:SetFont(STANDARD_TEXT_FONT, 14)
    chat:SetShadowColor(0, 0, 0, 1)
    chat:SetShadowOffset(1, -1)
    chat:SetJustifyH("LEFT")
    chat:SetFading(false)
    chat:SetMaxLines(50)
    chat:SetScript("OnEvent", OnChat)
    screen.chat = chat

    screen:SetScript("OnUpdate", OnUpdate)
    screen:SetScript("OnKeyDown", OnKeyDown)
    screen:SetScript("OnMouseDown", OnInput)
end

-- ============================================================================
-- OPEN AND CLOSE
-- ============================================================================

function Close()
    if not active then return end
    active = false
    -- First, so nothing below can leave you without an interface
    if hidUI then UIParent:Show() end
    hidUI = false
    screen:Hide()
    screen.chat:UnregisterAllEvents()
    MoveViewLeftStop()
    Strips.RestoreNames()
    RestoreZoom()
end

local function CanOpen()
    return not (InCombatLockdown() or UnitOnTaxi("player") or UnitIsDeadOrGhost("player")
        or UnitCastingInfo("player") or UnitChannelInfo("player")
        or (CinematicFrame and CinematicFrame:IsShown()) or (MovieFrame and MovieFrame:IsShown()))
end

local function Open()
    if active or not CanOpen() then return end
    if not screen then BuildScreen() end

    openedAt, factAge, lastFact = GetTime(), 0, nil
    screen:SetScale(UIParent:GetScale())
    ColorStrip(screen.top)
    ColorStrip(screen.bottom)
    local bgR, bgG, bgB, r, g, b = WindowColors()
    ColorFade(screen.fact.bgLeft, screen.fact.bgRight, bgR, bgG, bgB, 0.8)
    for _, line in ipairs(screen.fact.lines) do ColorFade(line[1], line[2], r, g, b, 0.9) end
    PlaceStrip(screen.top, 1)
    PlaceStrip(screen.bottom, 1)
    UpdateCharacter()
    UpdateTexts()
    NextFact()
    screen.fact:SetAlpha(0)
    screen.chat:Clear()
    for _, event in ipairs(CHAT_EVENTS) do screen.chat:RegisterEvent(event) end

    active = true
    screen:Show()
    -- Already hidden by hand (Alt-Z): leave it hidden afterwards too
    if UIParent:IsShown() then
        hidUI = true
        UIParent:Hide()
    end
    MoveViewLeftStart(CAMERA_SPEED)
    Strips.HideNames()
    ZoomCloser()
end

local function OnEvent(_, event, unit)
    if event == "PLAYER_FLAGS_CHANGED" then
        if unit and unit ~= "player" then return end
        if not UnitIsAFK("player") then
            dismissed = false
            Close()
        end
    elseif event == "UPDATE_BATTLEFIELD_STATUS" then
        for i = 1, MAX_BATTLEFIELD_QUEUES or 2 do
            if active and GetBattlefieldStatus(i) == "confirm" then
                Close()
                dismissed = true
            end
        end
    elseif active then
        Close()
        -- Leave the interface up for whatever came in; a fight can end and the screen come back
        dismissed = event ~= "PLAYER_REGEN_DISABLED"
    end
end

-- Checked on a slow tick as well, so it waits out a cast, a fight or a flight instead of missing its chance
local sinceCheck = 0
local function OnWatch(_, elapsed)
    sinceCheck = sinceCheck + elapsed
    if sinceCheck < 1 then return end
    sinceCheck = 0
    if not active and not dismissed and UnitIsAFK("player") then Open() end
end

function addon.ApplyAFKScreenSystem()
    if not IsModuleEnabled() then return end
    AFKModule.initialized, AFKModule.applied = true, true
    if not watcher then
        -- No parent either: its tick has to run while the interface is hidden
        watcher = CreateFrame("Frame")
        watcher:SetScript("OnEvent", OnEvent)
    end
    watcher:RegisterEvent("PLAYER_FLAGS_CHANGED")
    watcher:RegisterEvent("UPDATE_BATTLEFIELD_STATUS")
    for _, event in ipairs(INTERRUPTS) do watcher:RegisterEvent(event) end
    watcher:SetScript("OnUpdate", OnWatch)
end

function addon.RestoreAFKScreenSystem()
    AFKModule.applied = false
    Close()
    if watcher then
        watcher:UnregisterAllEvents()
        watcher:SetScript("OnUpdate", nil)
    end
end

function addon.RefreshAFKScreenSystem()
    if IsModuleEnabled() then
        addon.ApplyAFKScreenSystem()
    else
        addon.RestoreAFKScreenSystem()
    end
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function() addon.RefreshAFKScreenSystem() end)
