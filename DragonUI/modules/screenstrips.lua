-- MediEvil: the pieces the AFK screen (afkscreen.lua) and flight mode (flightmode.lua) share: strips across the screen in
-- the window style (Blue or class colour), their texts, and hiding the names floating over everyone's heads.

local addon = select(2, ...)
if not addon then return end

local CreateFrame = CreateFrame

local Strips = {}
addon.ScreenStrips = Strips

-- Short headlines (zone, guild, the fact) in the game's title font; names can be long, so they stay in the standard one
local TITLE_FONT = "Fonts\\MORPHEUS.TTF"
local GOLD_R, GOLD_G, GOLD_B = 1, 0.82, 0
local QUIET_R, QUIET_G, QUIET_B = 0.72, 0.76, 0.82

-- The names floating over everyone's heads, hidden while the screen is up
local NAME_CVARS = {
    "UnitNameOwn", "UnitNameNPC", "UnitNamePlayerGuild", "UnitNamePlayerPVPTitle", "UnitNameEnemyPlayerName",
    "UnitNameEnemyPetName", "UnitNameEnemyGuardianName", "UnitNameEnemyTotemName", "UnitNameFriendlyPlayerName",
    "UnitNameFriendlyPetName", "UnitNameFriendlyGuardianName", "UnitNameFriendlyTotemName",
    "UnitNameNonCombatCreatureName",
}

local function WindowColors()
    local ot = addon.ObjectiveTracker
    if ot and ot.WindowColors then return ot.WindowColors() end
    return 0.02, 0.05, 0.12, 0.35, 0.55, 0.9, 0.2, 0.4, 0.85
end

-- A strip across the screen: navy panel, title-bar fade in from both ends, a line on its inner edge
local function CreateStrip(parent, edge, height)
    local strip = CreateFrame("Frame", nil, parent)
    strip:SetHeight(height)
    strip.height, strip.edge = height, edge

    strip.bg = strip:CreateTexture(nil, "BACKGROUND")
    strip.bg:SetAllPoints()

    strip.left = strip:CreateTexture(nil, "BORDER")
    strip.left:SetTexture(1, 1, 1)
    strip.left:SetPoint("TOPLEFT")
    strip.left:SetPoint("BOTTOMRIGHT", strip, "BOTTOM")
    strip.right = strip:CreateTexture(nil, "BORDER")
    strip.right:SetTexture(1, 1, 1)
    strip.right:SetPoint("TOPRIGHT")
    strip.right:SetPoint("BOTTOMLEFT", strip, "BOTTOM")

    local inner = edge == "TOP" and "BOTTOM" or "TOP"
    strip.line = strip:CreateTexture(nil, "ARTWORK")
    strip.line:SetHeight(2)
    strip.line:SetPoint(inner .. "LEFT")
    strip.line:SetPoint(inner .. "RIGHT")
    return strip
end

local function ColorStrip(strip)
    local br, bg, bb, er, eg, eb, tr, tg, tb = WindowColors()
    -- Mostly navy with a hint of colour, as the windows' title bars read (their colour lies under the backdrop)
    strip.bg:SetTexture(br, bg, bb, 0.9)
    strip.left:SetGradientAlpha("HORIZONTAL", tr, tg, tb, 0.22, tr, tg, tb, 0.03)
    strip.right:SetGradientAlpha("HORIZONTAL", tr, tg, tb, 0.03, tr, tg, tb, 0.22)
    strip.line:SetTexture(er, eg, eb, 0.9)
end

-- offset 0 = in place, 1 = just off the screen
local function PlaceStrip(strip, offset)
    local y = strip.height * offset * (strip.edge == "TOP" and 1 or -1)
    local screen = strip:GetParent()
    strip:ClearAllPoints()
    strip:SetPoint(strip.edge .. "LEFT", screen, strip.edge .. "LEFT", 0, y)
    strip:SetPoint(strip.edge .. "RIGHT", screen, strip.edge .. "RIGHT", 0, y)
end

-- A texture pair that is solid in the middle and fades out to both sides
local function CreateFade(parent, layer)
    local left, right = parent:CreateTexture(nil, layer), parent:CreateTexture(nil, layer)
    left:SetTexture(1, 1, 1)
    right:SetTexture(1, 1, 1)
    return left, right
end

local function ColorFade(left, right, r, g, b, alpha)
    left:SetGradientAlpha("HORIZONTAL", r, g, b, 0, r, g, b, alpha)
    right:SetGradientAlpha("HORIZONTAL", r, g, b, alpha, r, g, b, 0)
end

local function CreateText(parent, size, point, x, y, font)
    local text = parent:CreateFontString(nil, "OVERLAY")
    text:SetFont(font or STANDARD_TEXT_FONT, size)
    text:SetShadowColor(0, 0, 0, 1)
    text:SetShadowOffset(1, -1)
    text:SetPoint(point, parent, point, x, y)
    return text
end

local function ClockText()
    if GetCVar("timeMgrUseMilitaryTime") == "1" then
        return date("%H:%M")
    end
    return tonumber(date("%I")) .. date(":%M %p")
end

local savedNames

local function HideNames()
    if savedNames then return end
    savedNames = {}
    for _, cvar in ipairs(NAME_CVARS) do
        local value = GetCVar(cvar)
        if value and value ~= "0" then
            savedNames[cvar] = value
            SetCVar(cvar, "0")
        end
    end
end

local function RestoreNames()
    if not savedNames then return end
    for cvar, value in pairs(savedNames) do SetCVar(cvar, value) end
    savedNames = nil
end

Strips.TITLE_FONT = TITLE_FONT
Strips.GOLD = { GOLD_R, GOLD_G, GOLD_B }
Strips.QUIET = { QUIET_R, QUIET_G, QUIET_B }
Strips.WindowColors = WindowColors
Strips.CreateStrip = CreateStrip
Strips.ColorStrip = ColorStrip
Strips.PlaceStrip = PlaceStrip
Strips.CreateFade = CreateFade
Strips.ColorFade = ColorFade
Strips.CreateText = CreateText
Strips.ClockText = ClockText
Strips.HideNames = HideNames
Strips.RestoreNames = RestoreNames
