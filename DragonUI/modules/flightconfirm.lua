-- MediEvil: asks before a long flight. A misclick on the flight map can cost minutes in the air with no way off, so the
-- destination is shown large before takeoff. Short flights leave at once, which also keeps the box from becoming a habit.
-- The idea is from FlightMap 3.0 by Dhask of Uther ("Confirm flights"). Settings: Enhancements tab, db.profile.taxi.
-- The time comes from GetTaxiNodeFlightTime() (Patch-Y, FrameXML/FlightTimer.lua). Without it nothing is asked.

local addon = select(2, ...)
if not addon then return end

local _G = _G
local POPUP = "DRAGONUI_CONFIRM_FLIGHT"
local LINE_GAP = 6

local details = {} -- the time and price line, one per popup frame

local function settings()
    return addon.db and addon.db.profile and addon.db.profile.taxi
end

-- The time in seconds when this flight should be asked about, nil to take off at once
local function timeToConfirm(index)
    local cfg = settings()
    if not cfg or not cfg.confirm or not _G.GetTaxiNodeFlightTime then return end
    if TaxiNodeGetType(index) ~= "REACHABLE" then return end
    -- Too poor to fly: let the click through, the game says so itself
    if (TaxiNodeCost(index) or 0) > GetMoney() then return end
    local seconds = GetTaxiNodeFlightTime(index)
    if seconds and seconds >= (cfg.confirm_minutes or 2) * 60 then
        return seconds
    end
end

StaticPopupDialogs[POPUP] = {
    text = "%s",
    button1 = "Fly",
    button2 = CANCEL,
    OnAccept = function(_, takeOff)
        takeOff()
    end,
    -- The popup frames are shared with the rest of the game: give this one back as it was
    OnHide = function(dialog)
        _G[dialog:GetName() .. "Text"]:SetFontObject(GameFontHighlight)
        if details[dialog] then details[dialog]:Hide() end
    end,
    timeout = 0,
    hideOnEscape = 1,
}

local function ask(index, seconds, takeOff)
    -- "Gadgetzan, Tanaris" -> "Gadgetzan"
    local name = TaxiNodeName(index) or ""
    local dialog = StaticPopup_Show(POPUP, name:match("^[^,]+") or name, nil, takeOff)
    if not dialog then
        takeOff()
        return
    end

    local text = _G[dialog:GetName() .. "Text"]
    text:SetFontObject(GameFontNormalHuge)

    local line = details[dialog]
    if not line then
        line = dialog:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        line:SetPoint("TOP", text, "BOTTOM", 0, -LINE_GAP)
        details[dialog] = line
    end
    local info = ("Flight time: %d:%02d"):format(math.floor(seconds / 60), seconds % 60)
    local cost = TaxiNodeCost(index) or 0
    if cost > 0 then
        info = info .. "     " .. GetCoinTextureString(cost)
    end
    line:SetText(info)
    line:Show()

    local button = _G[dialog:GetName() .. "Button1"]
    dialog:SetHeight(16 + text:GetHeight() + LINE_GAP + line:GetHeight() + 14 + button:GetHeight() + 16)
end

-- The pins are wrapped, not TakeTaxiNode: a flight an addon starts (Zygor) is no misclick. Pointing at a pin always
-- comes before clicking it, and the game makes the pins as the map needs them, so that is where each gets wrapped.
local wrapped = {}

local function wrapPin(button)
    if wrapped[button] then return end
    local original = button:GetScript("OnClick")
    if not original then return end
    wrapped[button] = true
    button:SetScript("OnClick", function(self, ...)
        local index = self:GetID()
        local seconds = timeToConfirm(index)
        if not seconds then
            StaticPopup_Hide(POPUP)
            return original(self, ...)
        end
        local mouseButton = ...
        ask(index, seconds, function() original(self, mouseButton) end)
    end)
end

if _G.TaxiNodeOnButtonEnter and _G.TaxiFrame then
    hooksecurefunc("TaxiNodeOnButtonEnter", wrapPin)
    -- The question goes away with the map
    TaxiFrame:HookScript("OnHide", function() StaticPopup_Hide(POPUP) end)
end
