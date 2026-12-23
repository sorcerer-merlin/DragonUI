-- MediEvil: flight mode. On a flight path the interface hides and leaves the view, the flight timer bar (Patch-Y
-- FlightTimer.lua), the chat and one strip in the window style with the zone and the clock. Idea from BenikUI's flight
-- mode, written from scratch.
-- It starts by itself. Escape (the stock key for a hidden interface) brings everything back for the rest of the flight;
-- opening the map or any other window shows the interface until that window closes.

local addon = select(2, ...)
if not addon then return end

local _G = _G
local UIParent = UIParent
local CreateFrame = CreateFrame
local InCombatLockdown = InCombatLockdown
local UnitOnTaxi = UnitOnTaxi
local GetTime = GetTime
local min, max = math.min, math.max
local ipairs, pairs = ipairs, pairs

local FlightModule = { initialized = false, applied = false }

if addon.RegisterModule then
    addon:RegisterModule("flightmode", FlightModule,
        "Flight Mode",
        "Hides the interface on flight paths and keeps the flight timer, the chat and the zone name; Escape brings it back",
        { lifecyclePrefix = "FlightMode" })
end

local Strips = addon.ScreenStrips

local STRIP_HEIGHT = 40
local SLIDE_TIME = 0.5
-- A moment to see yourself take off first
local START_DELAY = 1
local CHECK_TIME = 0.1
local HINT_TIME, HINT_FADE = 6, 1

-- Windows that aren't in Blizzard's own lists (UIPanelWindows, UISpecialFrames)
local MORE_WINDOWS = {
    "WorldMapFrame", "StaticPopup1", "StaticPopup2", "StaticPopup3", "StaticPopup4", "GameMenuFrame", "DropDownList1",
    "ReadyCheckFrame", "LFDDungeonReadyPopup", "ItemRefTooltip", "ChatMenu", "ContainerFrame1",
}

local screen, watcher
local active, dismissed, loading, hinted = false, false, false, false
local takeoff, openedAt
local ignored = {}
local moved = {}

local function IsModuleEnabled()
    return not addon.IsModuleEnabled or addon:IsModuleEnabled("flightmode")
end

-- ============================================================================
-- WINDOWS THAT NEED THE INTERFACE
-- ============================================================================

-- While the interface is hidden nothing counts as visible, so there a window counts once it is set to show; the ones
-- that already were when flight mode began (inside some closed window) are left out.
local function WindowOpen(name)
    local frame = _G[name]
    if type(frame) ~= "table" or not frame.IsShown then return false end
    if active then
        return frame:IsShown() and not ignored[name]
    end
    return frame:IsVisible()
end

local function AnyWindowOpen()
    for _, name in ipairs(MORE_WINDOWS) do
        if WindowOpen(name) then return true end
    end
    for name in pairs(UIPanelWindows) do
        if WindowOpen(name) then return true end
    end
    for _, name in ipairs(UISpecialFrames) do
        if WindowOpen(name) then return true end
    end
    return false
end

local function IgnoreIfShown(name)
    local frame = _G[name]
    if type(frame) == "table" and frame.IsShown and frame:IsShown() then ignored[name] = true end
end

local function NoteHiddenWindows()
    wipe(ignored)
    for _, name in ipairs(MORE_WINDOWS) do IgnoreIfShown(name) end
    for name in pairs(UIPanelWindows) do IgnoreIfShown(name) end
    for _, name in ipairs(UISpecialFrames) do IgnoreIfShown(name) end
end

-- ============================================================================
-- KEEPING THE CHAT AND THE FLIGHT BAR
-- ============================================================================

-- A new parent resets the strata and level of a frame and everything in it, so note them all and put them back
local function NoteLayers(frame, layers)
    layers[#layers + 1] = { frame, frame:GetFrameStrata(), frame:GetFrameLevel() }
    for _, child in ipairs({ frame:GetChildren() }) do NoteLayers(child, layers) end
    return layers
end

local function MoveTo(frame, parent)
    local layers = NoteLayers(frame, {})
    frame:SetParent(parent)
    -- Outermost first: setting a frame's layer carries its children along
    for _, layer in ipairs(layers) do
        layer[1]:SetFrameStrata(layer[2])
        layer[1]:SetFrameLevel(layer[3])
    end
end

local function Keep(frame)
    if frame and frame:GetParent() == UIParent and not frame:IsProtected() then
        moved[#moved + 1] = frame
        MoveTo(frame, screen)
    end
end

local function KeepFrames()
    Keep(FlightTimerBar)
    Keep(GENERAL_CHAT_DOCK)
    for i = 1, NUM_CHAT_WINDOWS do
        local chat = _G["ChatFrame" .. i]
        if chat then
            Keep(chat.DragonUITrackerPanel)
            Keep(chat)
            Keep(_G["ChatFrame" .. i .. "Tab"])
        end
    end
end

local function ReturnFrames()
    for _, frame in ipairs(moved) do
        if frame:GetParent() == screen then MoveTo(frame, UIParent) end
    end
    wipe(moved)
end

-- ============================================================================
-- THE SCREEN
-- ============================================================================

local function UpdateTexts()
    local zone, subzone = GetRealZoneText() or "", GetSubZoneText() or ""
    screen.zone:SetText(zone)
    screen.subzone:SetText(subzone ~= zone and subzone or "")
    screen.clock:SetText(Strips.ClockText())
end

local function OnUpdate(_, elapsed)
    local age = GetTime() - openedAt
    if age < SLIDE_TIME + 0.1 then
        local left = 1 - min(age / SLIDE_TIME, 1)
        Strips.PlaceStrip(screen.top, left * left)
    end

    if screen.hint:IsShown() then
        if age >= HINT_TIME then
            screen.hint:Hide()
        else
            screen.hint:SetAlpha(max(min(age / HINT_FADE, (HINT_TIME - age) / HINT_FADE, 1), 0))
        end
    end

    screen.tick = (screen.tick or 0) + elapsed
    if screen.tick >= 0.5 then
        screen.tick = 0
        UpdateTexts()
    end
end

local function BuildScreen()
    -- No parent, so it stays up while the interface is hidden. No mouse or keyboard: chat, keys and camera work as usual.
    screen = CreateFrame("Frame", "DragonUIFlightMode")
    screen:SetAllPoints(UIParent)
    screen:Hide()

    screen.top = Strips.CreateStrip(screen, "TOP", STRIP_HEIGHT)
    screen.top:SetFrameStrata("BACKGROUND")
    screen.subzone = Strips.CreateText(screen.top, 16, "LEFT", 24, 0)
    screen.subzone:SetTextColor(unpack(Strips.QUIET))
    screen.zone = Strips.CreateText(screen.top, 22, "CENTER", 0, 0, Strips.TITLE_FONT)
    screen.zone:SetTextColor(unpack(Strips.GOLD))
    screen.clock = Strips.CreateText(screen.top, 16, "RIGHT", -24, 0)

    screen.hint = Strips.CreateText(screen, 14, "TOP", 0, -(STRIP_HEIGHT + 14))
    screen.hint:SetTextColor(unpack(Strips.QUIET))
    screen.hint:Hide()

    screen:SetScript("OnUpdate", OnUpdate)
end

-- ============================================================================
-- OPEN AND CLOSE
-- ============================================================================

local function Close()
    if not active then return end
    active = false
    -- First, so nothing below can leave you without an interface
    if not UIParent:IsShown() then UIParent:Show() end
    ReturnFrames()
    screen:Hide()
    Strips.RestoreNames()
end

local function Open()
    if not screen then BuildScreen() end
    openedAt = GetTime()
    screen:SetScale(UIParent:GetScale())
    Strips.ColorStrip(screen.top)
    Strips.PlaceStrip(screen.top, 1)
    UpdateTexts()

    if hinted then
        screen.hint:Hide()
    else
        hinted = true
        local key = GetBindingKey("TOGGLEGAMEMENU")
        screen.hint:SetFormattedText("%s brings your interface back", key and GetBindingText(key, "KEY_") or "The game menu key")
        screen.hint:SetAlpha(0)
        screen.hint:Show()
    end

    NoteHiddenWindows()
    active = true
    screen:Show()
    KeepFrames()
    UIParent:Hide()
    Strips.HideNames()
end

local sinceCheck = 0
local function OnWatch(_, elapsed)
    sinceCheck = sinceCheck + elapsed
    if sinceCheck < CHECK_TIME then return end
    sinceCheck = 0

    if not UnitOnTaxi("player") then
        Close()
        takeoff, dismissed, hinted = nil, false, false
        return
    end
    takeoff = takeoff or GetTime()

    if active then
        if UIParent:IsShown() then
            -- Escape or the hide-interface key: yours for the rest of this flight
            dismissed = true
            Close()
        elseif AnyWindowOpen() then
            Close()
        end
    elseif not dismissed and not loading and GetTime() - takeoff >= START_DELAY and UIParent:IsShown()
        and not InCombatLockdown() and not AnyWindowOpen() then
        Open()
    end
end

local function OnEvent(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        loading = false
        return
    elseif event == "PLAYER_LEAVING_WORLD" then
        loading = true
    end
    Close()
end

function addon.ApplyFlightModeSystem()
    if not IsModuleEnabled() then return end
    FlightModule.initialized, FlightModule.applied = true, true
    if not watcher then
        -- No parent either: its tick has to run while the interface is hidden
        watcher = CreateFrame("Frame")
        watcher:SetScript("OnEvent", OnEvent)
    end
    for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_LEAVING_WORLD", "PLAYER_LOGOUT", "PLAYER_REGEN_DISABLED",
        "CINEMATIC_START", "PLAY_MOVIE" }) do
        watcher:RegisterEvent(event)
    end
    watcher:SetScript("OnUpdate", OnWatch)
end

function addon.RestoreFlightModeSystem()
    FlightModule.applied = false
    Close()
    if watcher then
        watcher:UnregisterAllEvents()
        watcher:SetScript("OnUpdate", nil)
    end
end

function addon.RefreshFlightModeSystem()
    if IsModuleEnabled() then
        addon.ApplyFlightModeSystem()
    else
        addon.RestoreFlightModeSystem()
    end
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function() addon.RefreshFlightModeSystem() end)
