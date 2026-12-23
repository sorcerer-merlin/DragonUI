-- Copyright (c) 2026 NeticSoul. Licensed under the MIT License; see LICENSE.

local addon = select(2, ...)

-- Our objectives tracker over the watch APIs; Blizzard's WatchFrame is silenced, never moved.

local OT = {}
addon.ObjectiveTracker = OT

local CONTAINER_W = 230
local HEADER_DROP = 6
-- WatchFrame's own layout numbers, so the rows land where Blizzard's did.
local LINE_H = 16                -- WATCHFRAME_LINEHEIGHT
local MULTI_LINE_H = 29          -- WATCHFRAME_MULTIPLE_LINEHEIGHT, the cap for a wrapped objective
local QUEST_GAP = 10             -- WATCHFRAME_QUEST_OFFSET, the gap between one quest and the next
local ITEM_WIDTH = 33            -- WATCHFRAME_ITEM_WIDTH
-- The old module anchored WatchFrameLines to the header's BOTTOMLEFT at -15, which put the first
-- title 37 below the frame top. Blizzard's stock 30 is tighter; this keeps the spacing you had.
local HEADER_GAP = 15
local CRITERIA_PER_ACHIEVEMENT = 5
-- QuestPOI_DisplayButton scales the tracker's own buttons to 0.9 of the template's 32px.
local BADGE_SIZE, ICON_SIZE = addon.QuestPOI.SIZE, 16
-- The title column IS the frame's left edge; the badge hangs outside it, off the title's TOPLEFT.
local BADGE_LIFT = 5
local BUTTON_INSET = -12
-- Screen-unit clearances (scale 1), same as NewEra's: off the screen edge, and above the bags bar.
local SCREEN_MARGIN, BAGS_GAP = 30, 4
-- Below this much room past the header the cap is dropped, so a tracker never shrinks to nothing.
local MIN_ROOM = 40
local MIN_CUSTOM_HEIGHT = 150
-- Rows scroll inside a clipped area, so the badges that hang left of the titles get a gutter inside it.
local GUTTER = math.ceil(BADGE_SIZE) + 2
-- Window style: padding inside the backdrop; the scroll bar sits in the right-hand padding.
local WINDOW_PAD = 8
local SCROLL_LINES = 1           -- text lines per mouse-wheel notch
local BAR_W = 3
local WINDOW_BACKDROP = {
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

-- Measured the way WatchFrame_OnLoad measures it, from a line's own dash at the current font.
local dashWidth = 10

-- WatchFrameLinkButtonTemplate_Highlight recolours the text instead of washing a texture over it.
local TITLE_IDLE = { 0.75, 0.61, 0 }
local LINE_IDLE = { 0.8, 0.8, 0.8 }

local QP = addon.QuestPOI

local frame, content, header, measure
-- content is the scroll child; bar is the thin position indicator beside it.
local scroll, bar
local blockPool = {}
-- `anchor` swallows every drag at FULLSCREEN so the tracker can sit at LOW, under the panels.
local anchor

-- Declared up here because build() and Refresh() close over them.
local savePosition, syncFadeHoverFrames

-- The same CVar WatchFrame_SetWidth reads, so the two layouts cannot drift apart.
-- A custom width overrides the CVar's two sizes; 280+ counts as wide for the header font and button.
local function trackerMetrics()
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    local custom = config and config.custom_width and tonumber(config.width)
    if custom then
        custom = math.max(150, math.min(custom, 600))
        return custom, custom - 12, custom >= 280
    end
    local cvar = GetCVar and GetCVar("watchFrameWidth")
    if cvar and cvar ~= "0" then return 306, 294, true end
    return 204, 192, false
end

-- MediEvil: the chat's Tracker Window style (chatextras.lua) copies the window title bar from here so both match:
-- title font size, bar height (header row + padding, as refreshWindowHeader sizes it) and the text's left inset.
function OT.TitleStyle()
    local _, _, wide = trackerMetrics()
    return wide and 14 or 12, 16 + WINDOW_PAD + HEADER_DROP - 2, WINDOW_PAD
end

-- MediEvil: window colours, Blue (the interface's theme) or the player's class colour. Class colour = border and
-- title bar gradient in full class colour, background the theme's navy with only a hint of the class mixed in
-- (a straight dark class shade turned bright classes such as rogue yellow or hunter green muddy olive).
-- Returns bg r,g,b, border r,g,b, title r,g,b; the chat's Tracker Window style reads the same set.
local NAVY_R, NAVY_G, NAVY_B = 0.02, 0.05, 0.12
local CLASS_BG_MIX = 0.08
function OT.WindowColors()
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    if config and config.window_color == "class" then
        local _, class = UnitClass("player")
        local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
        if c then
            local k = CLASS_BG_MIX
            return NAVY_R + (c.r - NAVY_R) * k, NAVY_G + (c.g - NAVY_G) * k, NAVY_B + (c.b - NAVY_B) * k,
                c.r, c.g, c.b, c.r, c.g, c.b
        end
    end
    return NAVY_R, NAVY_G, NAVY_B, 0.35, 0.55, 0.9, 0.2, 0.4, 0.85
end

local function fontSize()
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    return (config and config.font_size) or 12
end

-- Quest titles may be larger than objectives; unset means the same size as the objectives.
local function titleFontSize()
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    return (config and tonumber(config.title_font_size)) or fontSize()
end

local function customHeight()
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    local height = config and config.custom_height and tonumber(config.height)
    return (height and height >= MIN_CUSTOM_HEIGHT) and height or nil
end

-- Window style: a backdrop panel behind the tracker instead of text straight over the world.
local function windowStyle()
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    return config and config.window == true, (config and tonumber(config.window_alpha)) or 0.75
end

local function fullWrap()
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    return config and config.full_wrap == true
end

local function showHeader()
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    return not config or config.show_header ~= false
end

-- WatchFrame forgets its collapse on every reload; ours is our own state and keeps it.
local function setCollapsed(collapsed)
    OT.collapsed = collapsed
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    if config then config.collapsed = collapsed or nil end
end

-- ============================================================================
-- MODEL
-- ============================================================================

-- Ours, so the rows never depend on Blizzard's tracker having run its own pass first.
local mapQuests = {}

local function refreshMapQuests()
    for id in pairs(mapQuests) do mapQuests[id] = nil end
    -- The world map holds questPOI off on maps it would break, so the client lists none there.
    local worldMap = addon.WorldMap
    local held = worldMap and worldMap.HeldQuestRows and worldMap.HeldQuestRows()
    if held and #held > 0 then
        for i, row in ipairs(held) do mapQuests[row.questId] = i end
        return
    end
    if not (QuestMapUpdateAllQuests and QuestPOIGetQuestIDByVisibleIndex) then return end
    local count = QuestMapUpdateAllQuests()
    for i = 1, count or 0 do
        local questID = QuestPOIGetQuestIDByVisibleIndex(i)
        if questID then mapQuests[questID] = i end
    end
end

-- Blizzard's own rule: a quest on the map being shown gets a numbered pin, one off it only gets a
-- marker when it is ready to hand in.
local function badgeFor(questID, isComplete, counters)
    if questID and mapQuests[questID] then
        if isComplete then return { style = "complete" } end
        counters.numeric = counters.numeric + 1
        return { style = "numeric", number = counters.numeric }
    elseif isComplete then
        return { style = "completeOut" }
    end
end

-- "Lynx Collar: 0/8" reads as "0/8 Lynx Collar" in the tracker; Blizzard flips it the same way.
local function reverseObjective(text)
    local _, _, name, count = string.find(text, "(.*):%s(.*)")
    if name and count then return count .. " " .. name end
    return text
end

local function trackerOption(key)
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    return config and config[key] == true
end

-- QuestGuru-style tags: [15D] dungeon, [70R] raid, [10+] elite, [5G3] group of 3, [70P] PvP,
-- [80H] heroic, [77Y] daily. The tag strings come from QuestInfo.dbc, so match their English names.
local QUEST_TAGS = {
    { "heroic", "H" }, { "dungeon", "D" }, { "raid", "R" }, { "pvp", "P" },
    { "legendary", "L" }, { "escort", "E" }, { "elite", "+" },
}

local function questTagPrefix(level, questTag, suggestedGroup, isDaily)
    local tag = ""
    local lower = questTag and string.lower(questTag) or ""
    if string.find(lower, "group", 1, true) then
        tag = "G" .. ((suggestedGroup and suggestedGroup > 0) and suggestedGroup or "")
    else
        for _, entry in ipairs(QUEST_TAGS) do
            if string.find(lower, entry[1], 1, true) then tag = entry[2] break end
        end
    end
    if isDaily then tag = "Y" .. tag end
    return "[" .. (level or "?") .. tag .. "] "
end

local function questObjectives(index)
    local lines = {}
    local keepDone = trackerOption("show_done")
    for i = 1, GetNumQuestLeaderBoards(index) do
        local text, _, finished = GetQuestLogLeaderBoard(i, index)
        -- A finished objective drops off entirely, same as WatchFrame_DisplayTrackedQuests, unless
        -- the player keeps them (shown green with Quest Colours).
        if text and (keepDone or not finished) then
            lines[#lines + 1] = { text = reverseObjective(text), state = finished and "done" or nil }
        end
    end
    local required = GetQuestLogRequiredMoney(index)
    if required and required > 0 then
        local money = GetMoney()
        if money < required then
            lines[#lines + 1] = { text = GetMoneyString(money) .. " / " .. GetMoneyString(required) }
        end
    end
    return lines
end

local function collectQuests(blocks, counters)
    for watch = 1, GetNumQuestWatches() do
        local index = GetQuestIndexForWatch(watch)
        if index and index > 0 then
            local title, level, questTag, suggestedGroup, _, _, isComplete, isDaily, questID = GetQuestLogTitle(index)
            local _, item = GetQuestLogSpecialItemInfo(index)
            local objectives = questObjectives(index)
            -- Blizzard treats an objectiveless quest as ready to hand in.
            local failed = isComplete and isComplete < 0
            local unfinished = 0
            for _, entry in ipairs(objectives) do
                if entry.state ~= "done" then unfinished = unfinished + 1 end
            end
            local complete = not failed and ((isComplete and isComplete > 0) or unfinished == 0)
            if complete then
                local handIn = GetQuestLogCompletionText(index)
                objectives = (handIn and handIn ~= "") and { { text = handIn, state = "complete" } } or {}
            elseif failed and trackerOption("colors") then
                table.insert(objectives, 1, { text = FAILED, state = "failed" })
            end
            if trackerOption("tags") then
                title = questTagPrefix(level, questTag, suggestedGroup, isDaily) .. (title or "")
            end
            blocks[#blocks + 1] = {
                kind = "quest", watchIndex = watch, questLogIndex = index, questID = questID,
                title = title, level = level, complete = complete,
                titleColor = level and GetQuestDifficultyColor and GetQuestDifficultyColor(level) or nil,
                lines = objectives, badge = badgeFor(questID, complete, counters),
                -- Blizzard only builds the item button while the quest is still open.
                hasItem = item ~= nil and not complete,
                daily = isDaily and true or nil,
            }
        end
    end
end

-- A criterion with a required count above one carries its own "3/8" string; a progress-bar
-- achievement reports a single criterion and nothing else, so its bar text is the whole line.
local function achievementLines(id)
    local lines = {}
    for i = 1, math.min(GetAchievementNumCriteria(id), CRITERIA_PER_ACHIEVEMENT) do
        local text, _, done, quantity, required, _, _, _, quantityString = GetAchievementCriteriaInfo(id, i)
        if text and text ~= "" and not done then
            if required and required > 1 then
                text = text .. ": " .. (quantityString or (tostring(quantity) .. "/" .. tostring(required)))
            end
            lines[#lines + 1] = { text = text }
        elseif (not text or text == "") and quantityString and not done then
            lines[#lines + 1] = { text = quantityString }
        end
    end
    return lines
end

local function collectAchievements(blocks)
    if not GetTrackedAchievements then return end
    for _, id in ipairs({ GetTrackedAchievements() }) do
        if id and id > 0 then
            local _, name, _, completed, _, _, _, _, _, icon = GetAchievementInfo(id)
            if name and not completed then
                blocks[#blocks + 1] = {
                    kind = "achievement", achievementID = id, title = name, icon = icon,
                    lines = achievementLines(id),
                }
            end
        end
    end
end

-- Blizzard ticks its countdowns from WatchFrameLines' OnUpdate (WatchFrame_HandleQuestTimerUpdate);
-- ours would sit frozen between events, so the timer rows get their own second-by-second pass.
local timerBlocks = {}

local function tickTimers()
    if #timerBlocks == 0 or not GetQuestTimers then return end
    local seconds = { GetQuestTimers() }
    for index, block in ipairs(timerBlocks) do
        local line = block.lines and block.lines[1]
        if line and seconds[index] then line.text:SetText(SecondsToTime(seconds[index])) end
    end
end

local function collectTimers(blocks)
    if not GetQuestTimers then return end
    for i, seconds in ipairs({ GetQuestTimers() }) do
        local index = GetQuestIndexForTimer(i)
        if index and index > 0 then
            blocks[#blocks + 1] = {
                kind = "timer", questLogIndex = index, title = GetQuestLogTitle(index),
                lines = { { text = SecondsToTime(seconds) } },
            }
        end
    end
end

-- Other modules' blocks (tracked recipes), listed after the quests; a block may bring its own menu and click.
OT.collectors = OT.collectors or {}

function OT.AddCollector(collector)
    table.insert(OT.collectors, collector)
end

local function collect()
    local blocks = {}
    local counters = { numeric = 0 }
    refreshMapQuests()
    collectTimers(blocks)
    collectAchievements(blocks)
    collectQuests(blocks, counters)
    for _, collector in ipairs(OT.collectors) do collector(blocks) end
    return blocks
end

-- ============================================================================
-- INTERACTION
-- ============================================================================

-- QuestLog_OpenToQuest writes QuestLogFrame.selectedIndex, read on line 1 of Show Map's OnClick.
local function openQuestLogTo(index)
    if not (index and index > 0) then return end
    SelectQuestLogEntry(index)
    -- QuestLog_Update returns early while the frame is hidden, so the open has to do the redraw.
    if QuestLogFrame:IsShown() then QuestLog_Update() else ShowUIPanel(QuestLogFrame) end
end

-- Same entries WatchFrameDropDown_Initialize builds, in the same order.
local function blockMenu(block)
    local entries = { { text = block.title:GetText(), isTitle = true } }
    if block.kind == "quest" then
        local index = GetQuestIndexForWatch(block.watchIndex)
        if not index then return entries end
        entries[#entries + 1] = { text = OBJECTIVES_VIEW_IN_QUESTLOG, func = function()
            openQuestLogTo(GetQuestIndexForWatch(block.watchIndex))
        end }
        entries[#entries + 1] = { text = OBJECTIVES_STOP_TRACKING, func = function()
            RemoveQuestWatch(GetQuestIndexForWatch(block.watchIndex))
            OT.Refresh()
        end }
        local grouped = GetNumPartyMembers() > 0 or GetNumRaidMembers() > 1
        if GetQuestLogPushable(index) and grouped then
            entries[#entries + 1] = { text = SHARE_QUEST, func = function()
                SelectQuestLogEntry(GetQuestIndexForWatch(block.watchIndex))
                QuestLogPushQuest()
            end }
        end
    elseif block.kind == "achievement" then
        entries[#entries + 1] = { text = OBJECTIVES_STOP_TRACKING, func = function()
            RemoveTrackedAchievement(block.achievementID)
            OT.Refresh()
        end }
    elseif block.menu then
        for _, entry in ipairs(block.menu(block)) do entries[#entries + 1] = entry end
    end
    return entries
end

-- Our own popup, never UIDropDownMenu: that system keeps the last menu any addon opened in
-- UIDROPDOWNMENU_OPEN_MENU and the map re-reads it on every update.
local function onBlockClick(block, button)
    if button == "RightButton" then
        if addon.Menu then addon.Menu.Open(block, blockMenu(block)) end
        return
    end
    if block.kind == "quest" then
        local index = GetQuestIndexForWatch(block.watchIndex)
        if not index then return end
        if IsModifiedClick("CHATLINK") and ChatEdit_GetActiveWindow() then
            local link = GetQuestLink(index)
            if link then ChatEdit_InsertLink(link) end
            return
        end
        if IsModifiedClick("QUESTWATCHTOGGLE") then
            RemoveQuestWatch(index)
            OT.Refresh()
            return
        end
        -- The log renumbers when a collapsed header opens, so the index is fetched again after.
        ExpandQuestHeader(GetQuestSortIndex(index))
        openQuestLogTo(GetQuestIndexForWatch(block.watchIndex))
    elseif block.kind == "achievement" then
        if IsModifiedClick("CHATLINK") and ChatEdit_GetActiveWindow() then
            local link = GetAchievementLink(block.achievementID)
            if link then ChatEdit_InsertLink(link) end
            return
        end
        if not AchievementFrame then AchievementFrame_LoadUI() end
        if not AchievementFrame:IsShown() then AchievementFrame_ToggleAchievementFrame() end
        AchievementFrame_SelectAchievement(block.achievementID)
    elseif block.kind == "timer" and block.questLogIndex then
        openQuestLogTo(block.questLogIndex)
    elseif block.onClick then
        block.onClick(block, button)
    end
end
OT.ClickBlock = onBlockClick

-- Quest Colours: objective states, and hover brightens a colour instead of swapping it for white.
local STATE_COLORS = {
    done = { 0.2, 0.9, 0.2 },
    complete = { 0.2, 0.9, 0.2 },
    failed = { 1, 0.25, 0.25 },
}

local function brighten(r, g, b)
    return math.min(1, r + 0.25), math.min(1, g + 0.25), math.min(1, b + 0.25)
end

local function highlight(block, onEnter)
    local colors = trackerOption("colors")
    local tc = colors and block.titleColor
    if tc then
        if onEnter then
            block.title:SetTextColor(brighten(tc.r, tc.g, tc.b))
        else
            block.title:SetTextColor(tc.r, tc.g, tc.b)
        end
    elseif onEnter then
        block.title:SetTextColor(NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
    else
        block.title:SetTextColor(TITLE_IDLE[1], TITLE_IDLE[2], TITLE_IDLE[3])
    end
    for _, line in ipairs(block.lines) do
        if line.text:IsShown() then
            local r, g, b
            local state = colors and line.state and STATE_COLORS[line.state]
            if state then
                r, g, b = state[1], state[2], state[3]
                if onEnter then r, g, b = brighten(r, g, b) end
            elseif onEnter then
                r, g, b = HIGHLIGHT_FONT_COLOR.r, HIGHLIGHT_FONT_COLOR.g, HIGHLIGHT_FONT_COLOR.b
            elseif colors then
                r, g, b = 0.9, 0.9, 0.9
            else
                r, g, b = LINE_IDLE[1], LINE_IDLE[2], LINE_IDLE[3]
            end
            line.text:SetTextColor(r, g, b)
            line.dash:SetTextColor(r, g, b)
        end
    end
end
OT.Highlight = highlight

-- ============================================================================
-- ROWS
-- ============================================================================

-- QuestPOITemplate is a plain Button, so borrowing Blizzard's own POI costs the rows no protection
-- and keeps the click secure: WatchFrameQuestPOI_OnClick opens the map even in combat.
local POI_KINDS = { QUEST_POI_NUMERIC, QUEST_POI_COMPLETE_IN, QUEST_POI_COMPLETE_OUT }
local borrowed = {}

local function findPOI(questID)
    if not questID then return end
    for _, kind in ipairs(POI_KINDS) do
        local index = 1
        local button = _G["poiWatchFrameLines" .. kind .. "_" .. index]
        while button do
            if button.questId == questID and button:IsShown() then return button end
            index = index + 1
            button = _G["poiWatchFrameLines" .. kind .. "_" .. index]
        end
    end
end

-- Only our map shows our pick; with Blizzard's own map, its pick is the one the badges must wear.
local function ownsPick()
    local worldMap = addon.WorldMap
    return worldMap and worldMap.IsApplied and worldMap.IsApplied()
end

local function cropBorrowed(button)
    if not ownsPick() then return end
    QP.CropBlizzardPOI(button, button.questId ~= nil and button.questId == QP.GetFocus())
end

-- Blizzard's POI closes an open map on its own hidden pick, so ours stands in while it is open.
local function ourMapOpen()
    return ownsPick() and WorldMapFrame:IsShown()
end

-- Given back hidden: Blizzard's next pass re-parents nothing but does re-anchor and re-show it.
local function releasePOI(button)
    if not (button and borrowed[button]) then return end
    borrowed[button] = nil
    button:SetParent(WatchFrameLines)
    button:ClearAllPoints()
    button:Hide()
end

local function releaseBlockPOI(block)
    if block.poi then
        releasePOI(block.poi)
        block.poi = nil
    end
end

-- Alpha does not stop a click landing, and their rows are laid out under ours at alpha 0.
local muted = {}

local function muteRows(frame)
    for _, child in ipairs({ frame:GetChildren() }) do
        if child.IsMouseEnabled and child:IsMouseEnabled() then
            muted[child] = true
            child:EnableMouse(false)
        end
        muteRows(child)
    end
end

-- Only what we actually took, so nothing comes back clickable that Blizzard never made clickable.
local function unmuteRows()
    for child in pairs(muted) do
        child:EnableMouse(true)
        muted[child] = nil
    end
end

-- Borrowed WatchFrameItemN, like the POIs: their own OnClick is a secure UseQuestLogSpecialItem.
local itemOwner = {}             -- button -> block it hangs on, false while parked
local itemHooked = {}
local itemPark = CreateFrame("Frame")
itemPark:Hide()

-- Our own data has the last word: a stale Blizzard ID never lands on a quest without an item.
local function itemBlock(questLogIndex)
    for _, block in ipairs(blockPool) do
        if block.hasItem and block.questLogIndex == questLogIndex and block:IsShown() then
            return block
        end
    end
end

-- Hovering the item lights the quest it belongs to, same as hovering the badge.
local function itemHover(button, onEnter)
    local block = itemOwner[button]
    if block then highlight(block, onEnter) end
end

local function adoptItem(button, block)
    itemOwner[button] = block
    button:SetParent(block)
    -- SetParent re-levels the button, so its Cooldown child is lifted back over the icon by hand.
    button:SetFrameLevel(block:GetFrameLevel() + 1)
    _G[button:GetName() .. "Cooldown"]:SetFrameLevel(button:GetFrameLevel() + 1)
    -- Hidden while parked, so a cooldown started meanwhile never reached it; widget calls only.
    WatchFrameItem_UpdateCooldown(button)
    -- Clickable exactly when its row is: muteRows or the fade's click-through may have it off.
    muted[button] = nil
    button:EnableMouse(block:IsMouseEnabled())
    if itemHooked[button] then return end
    itemHooked[button] = true
    button:HookScript("OnEnter", function(self) itemHover(self, true) end)
    button:HookScript("OnLeave", function(self) itemHover(self, false) end)
    return true
end

-- Never Show/Hide them while borrowed: IsShown is Blizzard's word on which ones are live.
local function syncItems()
    local took
    for i = 1, WATCHFRAME_NUM_ITEMS or 0 do
        local button = _G["WatchFrameItem" .. i]
        local block = button and button:IsShown() and itemBlock(button:GetID())
        if block then
            if itemOwner[button] ~= block and adoptItem(button, block) then took = true end
            -- Blizzard's +10,-2 off a title line 24 short of its frame lands 2 inside our block's edge.
            button:ClearAllPoints()
            button:SetPoint("TOPRIGHT", block, "TOPRIGHT", -2, -2)
        elseif button and itemOwner[button] then
            -- Not back under WatchFrameLines: alpha 0 there still takes clicks.
            itemOwner[button] = false
            button:SetParent(itemPark)
        end
    end
    if took then syncFadeHoverFrames() end
end

-- Blizzard re-anchors every POI to its own hidden lines on each pass of its tracker.
local function afterWatchFrameUpdate()
    if not OT.silenced then return end
    muteRows(WatchFrameLines)
    for button, block in pairs(borrowed) do
        if block.poi == button and button:IsShown() then
            button:ClearAllPoints()
            button:SetPoint("TOPRIGHT", block.title, "TOPLEFT", 0, BADGE_LIFT)
        end
        cropBorrowed(button)
    end
    syncItems()
    -- Their pass is what builds the buttons, so the first one always lands after our rows exist.
    if ourMapOpen() then return end
    for _, block in ipairs(blockPool) do
        if block:IsShown() and block.questID and not block.poi and findPOI(block.questID) then
            OT.Refresh()
            return
        end
    end
end

-- Quest Banners: the client's own quest marks, as over NPCs in the world. A finished quest always gets
-- the yellow/blue "?" (cells 10/12 of Patch-Y's 8x2 ObjectIcons sheet); an open quest with a number on
-- the map keeps its number circle (it matches the map and minimap); any other open quest gets the grey
-- "?" (Patch-Y QuestBannerGrey, made from cell 10).
local BANNER_SHEET = "Interface\\Minimap\\ObjectIcons"
local BANNER_GREY = "Interface\\Minimap\\QuestBannerGrey"
-- The banner's art fills its cell top to bottom, so 20 matches the number ring's visible height.
local BANNER_SIZE = 20

-- Number circle, borrowed POI and banner share one centre: the middle of the title's first line, in
-- the badge gutter. Set after the title font, since the line height follows it.
local function placeMarks(block, titleSize)
    local y = -(titleSize / 2 + 1)
    for _, mark in ipairs({ block.badge, block.banner, block.poi }) do
        if mark then
            mark:ClearAllPoints()
            mark:SetPoint("CENTER", block.title, "TOPLEFT", -BADGE_SIZE / 2, y)
        end
    end
end

local function styleBanner(block, data)
    local banner = block.banner
    if data.complete then
        local cell = data.daily and 12 or 10
        local col, row = cell % 8, math.floor(cell / 8)
        banner.tex:SetTexture(BANNER_SHEET)
        banner.tex:SetTexCoord(col / 8, (col + 1) / 8, row / 2, (row + 1) / 2)
    else
        banner.tex:SetTexture(BANNER_GREY)
        banner.tex:SetTexCoord(0, 1, 0, 1)
    end
    banner:Show()
end

-- Our map module when it is on; otherwise Blizzard's own (Mapster and the stock map both answer it).
local function openMapToQuest(questID)
    if not questID then return end
    -- The map is protected, so a closed one stays closed in combat and the click is dropped.
    if InCombatLockdown() and not WorldMapFrame:IsShown() then return end
    QP.SetFocus(questID)
    local worldMap = addon.WorldMap
    if worldMap and worldMap.OpenToQuest then
        worldMap.OpenToQuest(questID)
        if worldMap.FlashQuestPOI then worldMap.FlashQuestPOI(questID) end
    elseif WorldMap_OpenToQuest then
        WorldMap_OpenToQuest(questID)
    end
end

local function styleBadge(block, data)
    local onMap = data.badge and data.badge.number
    if data.kind == "quest" and trackerOption("banners") and (data.complete or not onMap) then
        releaseBlockPOI(block)
        block.badge:Hide()
        styleBanner(block, data)
        return
    end
    block.banner:Hide()
    local poi = block.questID and not ourMapOpen() and findPOI(block.questID)
    if block.poi and block.poi ~= poi then releaseBlockPOI(block) end
    if poi then
        block.poi, borrowed[poi] = poi, block
        poi:SetParent(block)
        -- muteRows took its mouse while it still hung off WatchFrameLines.
        muted[poi] = nil
        poi:EnableMouse(true)
        poi:ClearAllPoints()
        poi:SetPoint("TOPRIGHT", block.title, "TOPLEFT", 0, BADGE_LIFT)
        cropBorrowed(poi)
        block.badge:Hide()
        return
    end
    local badge = data.badge
    if not badge then
        block.badge:Hide()
        return
    end
    QP.SetStyle(block.badge, badge.style, badge.number,
        block.questID ~= nil and block.questID == QP.GetFocus())
    block.badge:Show()
end

local function acquireBlock(index)
    local block = blockPool[index]
    if block then return block end

    block = CreateFrame("Button", nil, content)
    block:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    block.title = block:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    block.title:SetPoint("TOPLEFT", block, "TOPLEFT", 0, 0)
    block.title:SetJustifyH("LEFT")

    -- WatchFrame anchors the POI button here and WatchFrameQuestPOI_OnClick opens the map to it.
    block.badge = QP.Create(block, BADGE_SIZE)
    block.badge:SetPoint("TOPRIGHT", block.title, "TOPLEFT", 0, BADGE_LIFT)
    block.badge:RegisterForClicks("LeftButtonUp")
    block.badge:SetScript("OnClick", function(self)
        local questID = self:GetParent().questID
        local worldMap = addon.WorldMap
        if not (questID and worldMap and worldMap.OpenToQuest) then return end
        -- The map is protected, so a closed one stays closed in combat and the click is dropped.
        if InCombatLockdown() and not WorldMapFrame:IsShown() then return end
        -- Focused first: SetMapByID can drive Blizzard's reselect before OpenToQuest returns.
        QP.SetFocus(questID)
        worldMap.OpenToQuest(questID)
        if worldMap.FlashQuestPOI then worldMap.FlashQuestPOI(questID) end
    end)
    -- Hovering the badge lights the quest it belongs to, same as hovering its text.
    block.badge:SetScript("OnEnter", function(self) highlight(self:GetParent(), true) end)
    block.badge:SetScript("OnLeave", function(self) highlight(self:GetParent(), false) end)

    -- Quest Banners mode: the quest mark, in the badge's place.
    block.banner = CreateFrame("Button", nil, block)
    block.banner:SetSize(BANNER_SIZE, BANNER_SIZE)
    block.banner:SetPoint("TOPRIGHT", block.title, "TOPLEFT", -3, BADGE_LIFT)
    block.banner.tex = block.banner:CreateTexture(nil, "ARTWORK")
    block.banner.tex:SetAllPoints(block.banner)
    block.banner:RegisterForClicks("LeftButtonUp")
    block.banner:SetScript("OnClick", function(self) openMapToQuest(self:GetParent().questID) end)
    block.banner:SetScript("OnEnter", function(self) highlight(self:GetParent(), true) end)
    block.banner:SetScript("OnLeave", function(self) highlight(self:GetParent(), false) end)
    block.banner:Hide()

    block.icon = block:CreateTexture(nil, "ARTWORK")
    block.icon:SetSize(ICON_SIZE, ICON_SIZE)
    block.icon:SetPoint("RIGHT", block.title, "LEFT", -4, 0)
    block.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    block.lines = {}
    block:SetScript("OnClick", function(self, button) onBlockClick(self, button) end)
    block:SetScript("OnEnter", function(self)
        highlight(self, true)
        if self.onEnter then self.onEnter(self) end
        -- MediEvil Ages: quest ID tooltip (client setting showQuestIDs, Patch-Y FrameXML/QuestIDs.lua)
        if self.kind == "quest" and self.questID and MediEvil_AddQuestIDLine and MediEvil_QuestIDsShown() then
            local index = self.watchIndex and GetQuestIndexForWatch(self.watchIndex)
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
            GameTooltip:SetText((index and GetQuestLogTitle(index)) or "")
            MediEvil_AddQuestIDLine(GameTooltip, self.questID)
        end
    end)
    block:SetScript("OnLeave", function(self)
        highlight(self, false)
        if self.onLeave then self.onLeave(self) end
        if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
    end)
    blockPool[index] = block
    return block
end

local function acquireLine(block, index)
    local line = block.lines[index]
    if line then return line end
    line = {}
    line.dash = block:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    line.dash:SetJustifyH("LEFT")
    line.text = block:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    line.text:SetJustifyH("LEFT")
    block.lines[index] = line
    return line
end

local function fillBlock(block, data, width, size, titleSize)
    block.kind = data.kind
    block.watchIndex, block.questLogIndex = data.watchIndex, data.questLogIndex
    block.questID, block.achievementID = data.questID, data.achievementID
    block.hasItem = data.hasItem
    block.menu, block.onClick, block.ref = data.menu, data.onClick, data.ref
    block.onEnter, block.onLeave = data.onEnter, data.onLeave
    block.titleColor = data.titleColor
    block.title:SetText(data.title or "")

    if data.icon then
        block.icon:SetTexture(data.icon)
        block.icon:Show()
        block.badge:Hide()
        block.banner:Hide()
        releaseBlockPOI(block)
    else
        block.icon:Hide()
        styleBadge(block, data)
    end

    -- Only the size changes: keeping each widget's own font path is what the old module did, and
    -- swapping in a narrow face made everything read a size smaller than it claimed.
    titleSize = titleSize or size
    local titlePath, _, titleFlags = block.title:GetFont()
    block.title:SetFont(titlePath, titleSize, titleFlags)
    placeMarks(block, titleSize)
    -- WatchFrame_SetLine narrows an item quest's first two visual rows so they clear the button.
    local itemRows = data.hasItem and 0 or 2
    block.title:SetWidth(itemRows < 2 and width - ITEM_WIDTH or width)

    -- WatchFrame chains its lines with a +FONTSPACING overlap, so a 16px row advances by 14.
    local spacing = (LINE_H - size) / 2
    -- Blizzard caps a wrapped line at two rows; full wrap (the rows scroll now) lets it grow.
    -- A row is LINE_H for Blizzard's sizes and grows with a larger font (titles can be bigger).
    local full = fullWrap()
    local function rowHeight(region, fontSize)
        local lineH = math.max(LINE_H, fontSize + 4)
        local height = region:GetStringHeight()
        if full then return math.max(lineH, math.ceil(height) + lineH - fontSize) end
        return height > lineH and (lineH + MULTI_LINE_H - LINE_H) or lineH
    end

    local titleLine = math.max(LINE_H, titleSize + 4)
    local titleHeight = rowHeight(block.title, titleSize)
    itemRows = itemRows + (titleHeight > titleLine and 2 or 1)
    -- Every row's top and height, for scrolling that stops on whole text lines.
    local rows = block.rows or {}
    block.rows = rows
    for index = #rows, 1, -1 do rows[index] = nil end
    rows[1] = { top = 0, height = titleHeight, region = block.title, title = true }
    local y = titleHeight - (titleLine - titleSize) / 2
    local shown = 0
    for _, entry in ipairs(data.lines) do
        shown = shown + 1
        local line = acquireLine(block, shown)
        local path, _, flags = line.text:GetFont()
        line.dash:SetFont(path, size, flags)
        line.text:SetFont(path, size, flags)
        line.dash:SetText(QUEST_DASH)
        line.dash:ClearAllPoints()
        -- Dash sits on the title's own left edge; only the text is pushed in by its width.
        line.dash:SetPoint("TOPLEFT", block, "TOPLEFT", 0, -y)
        line.text:SetWidth(width - dashWidth - (itemRows < 2 and ITEM_WIDTH or 0))
        line.text:SetText(entry.text)
        line.state = entry.state
        line.text:ClearAllPoints()
        line.text:SetPoint("TOPLEFT", block, "TOPLEFT", dashWidth, -y)
        local height = rowHeight(line.text, size)
        itemRows = itemRows + (height > LINE_H and 2 or 1)
        -- Blizzard clamps a wrapped objective to two lines rather than letting it grow.
        if height == MULTI_LINE_H and not full then line.text:SetHeight(MULTI_LINE_H) else line.text:SetHeight(0) end
        line.dash:Show()
        line.text:Show()
        rows[#rows + 1] = { top = y, height = height, region = line.text }
        y = y + height - spacing
    end
    for index = shown + 1, #block.lines do
        block.lines[index].dash:Hide()
        block.lines[index].text:Hide()
    end

    block:SetWidth(width)
    block:SetHeight(math.max(y, BADGE_SIZE))
    highlight(block, false)
end

-- ============================================================================
-- HEADER
-- ============================================================================

local BLUE_BUTTONS = "Interface\\Buttons\\UI-Panel-"

-- Window style: a title bar the full width of the panel, text flush left, the interface's blue
-- collapse/expand art (Patch-Y) instead of the red atlas.
local function refreshWindowHeader(count, wide)
    local bg = header.background
    bg:SetTexture(1, 1, 1, 1)
    bg:SetTexCoord(0, 1, 0, 1)
    bg:SetAlpha(1)
    local _, _, _, _, _, _, tr, tg, tb = OT.WindowColors()
    bg:SetGradientAlpha("HORIZONTAL", tr, tg, tb, 0.6, tr, tg, tb, 0.08)
    bg:ClearAllPoints()
    bg:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, -4)
    bg:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -4, -4)
    bg:SetHeight(header:GetHeight() + WINDOW_PAD + HEADER_DROP - 2)
    -- The window stays up when empty, so its title bar does too.
    if showHeader() then bg:Show() else bg:Hide() end

    local path, _, flags = header.text:GetFont()
    header.text:SetFont(path, wide and 14 or 12, flags)
    header.text:SetText(OBJECTIVES_TRACKER_LABEL .. " (" .. count .. ")")
    -- Centred on the bar itself, not top-aligned to the header row below its top edge.
    header.text:ClearAllPoints()
    header.text:SetPoint("LEFT", bg, "LEFT", WINDOW_PAD, 0)

    local toggle = header.toggle
    toggle:SetSize(22, 22)
    toggle:ClearAllPoints()
    toggle:SetPoint("RIGHT", bg, "RIGHT", -4, 0)
    local name = OT.collapsed and "ExpandButton" or "CollapseButton"
    local function skin(tex, file, blend)
        tex:SetTexture(BLUE_BUTTONS .. file)
        tex:SetTexCoord(0, 1, 0, 1)
        tex:SetAllPoints(toggle)
        tex:SetBlendMode(blend or "BLEND")
    end
    skin(toggle:GetNormalTexture(), name .. "-Up")
    skin(toggle:GetPushedTexture(), name .. "-Down")
    skin(toggle:GetHighlightTexture(), "MinimizeButton-Highlight", "ADD")
end

local function refreshHeaderArt(count, width, wide)
    if windowStyle() then return refreshWindowHeader(count, wide) end
    local btnW, btnH = wide and 18 or 13, wide and 19 or 14

    header.text:ClearAllPoints()
    header.text:SetPoint("TOPLEFT", header, "TOPLEFT", 0, 0)
    header.background:SetVertexColor(1, 1, 1, 1)
    header.background:SetAtlasTexture("QuestTracker-Header", true)
    header.background:SetSize(width, width / 8)
    header.background:SetAlpha(0.9)
    header.background:ClearAllPoints()
    header.background:SetPoint("RIGHT", header.toggle, "RIGHT", 0, 0)
    if count > 0 and showHeader() and not (IsAddOnLoaded and IsAddOnLoaded("QuestHelper")) then
        header.background:Show()
    else
        header.background:Hide()
    end

    local path, _, flags = header.text:GetFont()
    header.text:SetFont(path, wide and 14 or 12, flags)
    header.text:SetText(OBJECTIVES_TRACKER_LABEL .. " (" .. count .. ")")

    header.toggle:SetSize(btnW, btnH)
    header.toggle:ClearAllPoints()
    header.toggle:SetPoint("TOPRIGHT", header, "TOPRIGHT", BUTTON_INSET, 1)
    local normal = OT.collapsed and "QuestTracker-Expand" or "QuestTracker-Collapse"
    local pushed = OT.collapsed and "QuestTracker-Expand-Pressed" or "QuestTracker-Collapse-Pressed"
    local function skin(tex, atlas, blend)
        if not (tex and addon.functions and addon.functions.UnpackAtlas) then return end
        local file, _, _, left, right, top, bottom = addon.functions.UnpackAtlas(atlas)
        if not file then return end
        tex:SetTexture(file)
        tex:SetTexCoord(left, right, top, bottom)
        tex:SetAllPoints(header.toggle)
        if blend then tex:SetBlendMode(blend) end
    end
    skin(header.toggle:GetNormalTexture(), normal)
    skin(header.toggle:GetPushedTexture(), pushed)
    skin(header.toggle:GetHighlightTexture(), "QuestTracker-Red-Highlight", "ADD")
end

-- ============================================================================
-- AUTO-QUEST POP-UPS
-- ============================================================================

-- Cata 4.3.4's "Click to complete quest" / "Quest Discovered!" pop-ups, rebuilt from its
-- WatchFrameAutoQuestPopUpTemplate with its own art and sound (both in Patch-Y). 3.3.5 has no remote
-- turn-in, so the server drives them over addon whispers with prefix "questpopup" (CONTRACTS):
--   in:  COMPLETE <questID>[ <title>]   OFFER <questID>[ <title>]   CLEAR <questID>
--   out: TURNIN <questID>   VIEW <questID>   SYNC (after a loading screen, to get the open ones back)
-- The server remembers the quest giver and opens its reward / details window on TURNIN / VIEW.

local POPUP_PREFIX = "questpopup"
local POPUP_PARTS = "Interface\\QuestFrame\\AutoQuest-Parts"
local POPUP_EDGE_LR = "Interface\\QuestFrame\\AutoQuestToastBorder-LeftRight"
local POPUP_EDGE_TB = "Interface\\QuestFrame\\AutoQuestToastBorder-TopBot"
local POPUP_SOUND = "Sound\\Interface\\AutoQuestComplete.ogg"
local POPUP_BOX_H = 60           -- the template's ScrollChild
local POPUP_CELL = 72            -- WatchFrameAutoQuest_OnUpdate's height, box plus margins
local POPUP_TOP = 8              -- box top inside its cell
local POPUP_ICON_HANG = 30       -- QuestIcon-Large is centred on the box's left edge
local POPUP_SLIDE = 0.4          -- WatchFrameAutoQuest_SlideIn(frame, 0.4)
local POPUP_DROP = 20            -- how far above its place a new pop-up starts its slide

-- Texture coordinates of the template's virtual textures (Cata WatchFrame.xml).
local POPUP_COORDS = {
    TopLeft = { 0.02539063, 0.05664063, 0.01562500, 0.26562500 },
    TopRight = { 0.02539063, 0.05664063, 0.29687500, 0.54687500 },
    BotLeft = { 0.02539063, 0.05664063, 0.57812500, 0.82812500 },
    BotRight = { 0.06054688, 0.09179688, 0.01562500, 0.26562500 },
    Exclamation = { 0.13476563, 0.17187500, 0.01562500, 0.53125000 },
    QuestionMark = { 0.17578125, 0.21289063, 0.01562500, 0.53125000 },
    WhiteFlash = { 0.21679688, 0.29882813, 0.01562500, 0.67187500 },
    Large = { 0.30273438, 0.41992188, 0.01562500, 0.95312500 },
}

-- Cata's GlobalStrings; a locale may override them, a missing key must not reach AceLocale's handler.
local function popupText(key, fallback)
    local L = addon.L
    return (L and rawget(L, key)) or fallback
end

local popups = {}                -- in arrival order: { questID, kind = "COMPLETE"|"OFFER", title, seen }
local popupBoxes = {}

local function sendPopup(text)
    SendAddonMessage(POPUP_PREFIX, text, "WHISPER", UnitName("player"))
end

local function questLogIndexByID(questID)
    for index = 1, GetNumQuestLogEntries() do
        local _, _, _, _, isHeader, _, _, _, id = GetQuestLogTitle(index)
        if not isHeader and id == questID then return index end
    end
end

local function findPopup(questID)
    for index, popup in ipairs(popups) do
        if popup.questID == questID then return index, popup end
    end
end

local function removePopup(questID)
    local index = findPopup(questID)
    if index then table.remove(popups, index) end
    return index ~= nil
end

local function partsTexture(parent, layer, key, width, height, blend)
    local texture = parent:CreateTexture(nil, layer)
    texture:SetTexture(POPUP_PARTS)
    texture:SetTexCoord(unpack(POPUP_COORDS[key]))
    texture:SetSize(width, height)
    if blend then texture:SetBlendMode(blend) end
    return texture
end

-- An alpha pulse up by `peak` and back, hiding its texture when done (the template's Flash groups).
local function pulse(texture, peak, onDone)
    local group = texture:CreateAnimationGroup()
    local up = group:CreateAnimation("Alpha")
    up:SetChange(peak)
    up:SetDuration(0.25)
    up:SetOrder(1)
    local down = group:CreateAnimation("Alpha")
    down:SetChange(-peak)
    down:SetDuration(0.25)
    down:SetStartDelay(0.05)
    down:SetOrder(2)
    group:SetScript("OnFinished", function()
        texture:Hide()
        if onDone then onDone() end
    end)
    group:SetScript("OnStop", function() texture:Hide() end)
    return group
end

local function placePopup(box, slide)
    local y = box.baseY - (slide or 0)
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", frame, "TOPLEFT", box.baseLeft, y)
    box:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -box.baseRight, y)
end

-- WatchFrameAutoQuest_OnUpdate slides the pop-up out of a clip; here it drops into place and fades
-- in, which needs no relayout per frame. The shine and the icon flash play once it lands.
local function slideUpdate(box, elapsed)
    box.slideTime = box.slideTime + elapsed
    local progress = math.min(1, box.slideTime / POPUP_SLIDE)
    box:SetAlpha(progress)
    placePopup(box, -POPUP_DROP * (1 - progress))
    if progress >= 1 then
        box:SetScript("OnUpdate", nil)
        box.shine:SetAlpha(0)
        box.shine:Show()
        box.shine.flash:Play()
        box.iconShine:SetAlpha(0)
        box.iconShine:Show()
        box.iconShine.flash:Play()
    end
end

local function acquirePopup(index)
    local box = popupBoxes[index]
    if box then return box end

    box = CreateFrame("Button", nil, frame)
    box:SetHeight(POPUP_BOX_H)
    box:RegisterForClicks("LeftButtonUp")

    local bg = box:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(box)
    bg:SetTexture(0, 0, 0, 0.5)

    local corners = {}
    for key, point in pairs({ TopLeft = { "TOPLEFT", -4, 4 }, TopRight = { "TOPRIGHT", 4, 4 },
                              BotLeft = { "BOTTOMLEFT", -4, -4 }, BotRight = { "BOTTOMRIGHT", 4, -4 } }) do
        local corner = partsTexture(box, "BORDER", key, 16, 16)
        corner:SetPoint(point[1], box, point[1], point[2], point[3])
        corners[key] = corner
    end
    -- The edges are one even line along their length, so stretching them looks the same as Cata's tiling.
    local function edge(file, l, r, t, b, a1, c1, p1, a2, c2, p2)
        local texture = box:CreateTexture(nil, "BORDER")
        texture:SetTexture(file)
        texture:SetTexCoord(l, r, t, b)
        texture:SetPoint(a1, corners[c1], p1)
        texture:SetPoint(a2, corners[c2], p2)
        return texture
    end
    -- Each edge runs along one side of its two corners and keeps the template's 8 px thickness.
    edge(POPUP_EDGE_LR, 0, 0.5, 0, 1, "TOPLEFT", "TopLeft", "BOTTOMLEFT", "BOTTOMLEFT", "BotLeft", "TOPLEFT"):SetWidth(8)
    edge(POPUP_EDGE_LR, 0.5, 1, 0, 1, "TOPRIGHT", "TopRight", "BOTTOMRIGHT", "BOTTOMRIGHT", "BotRight", "TOPRIGHT"):SetWidth(8)
    edge(POPUP_EDGE_TB, 0, 1, 0, 0.5, "TOPLEFT", "TopLeft", "TOPRIGHT", "TOPRIGHT", "TopRight", "TOPLEFT"):SetHeight(8)
    edge(POPUP_EDGE_TB, 0, 1, 0.5, 1, "BOTTOMLEFT", "BotLeft", "BOTTOMRIGHT", "BOTTOMRIGHT", "BotRight", "BOTTOMLEFT"):SetHeight(8)

    box.iconBg = partsTexture(box, "ARTWORK", "Large", 60, 60)
    box.iconBg:SetPoint("CENTER", box, "LEFT", 0, 0)
    box.exclamation = partsTexture(box, "OVERLAY", "Exclamation", 19, 33)
    box.exclamation:SetPoint("CENTER", box.iconBg, "CENTER", 0.5, 0)
    box.questionMark = partsTexture(box, "OVERLAY", "QuestionMark", 19, 33)
    box.questionMark:SetPoint("CENTER", box.iconBg, "CENTER", 0.5, 0)

    box.questName = box:CreateFontString(nil, "ARTWORK", "QuestFont_Large")
    box.questName:SetTextColor(1, 1, 1)
    box.topText = box:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    box.bottomText = box:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    box.bottomText:SetPoint("BOTTOM", box, "BOTTOM", 0, 4)
    box.bottomText:SetPoint("LEFT", box.iconBg, "RIGHT", -6, 0)
    box.bottomText:SetPoint("RIGHT", box, "RIGHT", -8, 0)

    box.shine = box:CreateTexture(nil, "ARTWORK")
    box.shine:SetTexture(1, 1, 1)
    box.shine:SetBlendMode("ADD")
    box.shine:SetPoint("TOPLEFT", box, "TOPLEFT", -1, 1)
    box.shine:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 1, -1)
    box.shine:Hide()
    box.shine.flash = pulse(box.shine, 0.4)

    box.iconShine = partsTexture(box, "OVERLAY", "WhiteFlash", 42, 42, "ADD")
    box.iconShine:SetPoint("CENTER", box.iconBg, "CENTER", 0, 0)
    box.iconShine:Hide()
    box.iconShine.flash = pulse(box.iconShine, 0.9, function()
        if box.kind == "COMPLETE" then box.flash:Show() end
    end)

    -- A completed quest keeps blinking: the button highlight over the top line and a red icon flash.
    box.flash = CreateFrame("Frame", nil, box)
    box.flash:SetAllPoints(box)
    box.flash:Hide()
    local highlight = box.flash:CreateTexture(nil, "BORDER")
    highlight:SetTexture("Interface\\Buttons\\UI-Panel-Button-Highlight")
    highlight:SetTexCoord(0, 0.625, 0, 0.6875)
    highlight:SetBlendMode("ADD")
    highlight:SetPoint("TOPLEFT", box, "TOPLEFT", 14, -2)
    highlight:SetPoint("TOPRIGHT", box, "TOPRIGHT", -2, -2)
    highlight:SetHeight(28)
    local iconFlash = partsTexture(box.flash, "OVERLAY", "WhiteFlash", 42, 42, "ADD")
    iconFlash:SetPoint("CENTER", box, "LEFT", 0, 0)
    iconFlash:SetAlpha(0.5)
    -- Cata blinks red; blue matches Patch-Y's blue highlight band and the rest of the blue UI. A deep blue
    -- with almost no red, because the flash adds onto the maroon badge and a light blue reads lavender there.
    iconFlash:SetVertexColor(0.1, 0.4, 1)
    box.flash:SetScript("OnShow", function(self) UIFrameFlash(self, 0.75, 0.75, -1, nil) end)
    box.flash:SetScript("OnHide", function(self) UIFrameFlashStop(self) end)

    box:SetScript("OnClick", function(self)
        if not self.questID then return end
        sendPopup((self.kind == "OFFER" and "VIEW " or "TURNIN ") .. self.questID)
        removePopup(self.questID)
        OT.Refresh()
    end)

    popupBoxes[index] = box
    return box
end

local function fillPopup(box, popup)
    local logIndex = questLogIndexByID(popup.questID)
    local title = logIndex and GetQuestLogTitle(logIndex) or popup.title
    local fresh = box.questID ~= popup.questID
    local wasOffer = box.kind == "OFFER"
    box.questID, box.kind = popup.questID, popup.kind

    box.questName:ClearAllPoints()
    box.topText:ClearAllPoints()
    if popup.kind == "COMPLETE" then
        box.questionMark:Show()
        box.exclamation:Hide()
        box.topText:SetText(popupText("QUEST_WATCH_POPUP_CLICK_TO_COMPLETE", "Click to complete quest"))
        box.bottomText:Hide()
        box.topText:SetPoint("TOP", box, "TOP", 0, -12)
        box.questName:SetPoint("TOP", box, "TOP", 0, -32)
        if not fresh and wasOffer then box.flash:Show() end
    else
        box.questionMark:Hide()
        box.exclamation:Show()
        box.topText:SetText(popupText("QUEST_WATCH_POPUP_QUEST_DISCOVERED", "Quest Discovered!"))
        box.bottomText:SetText(popupText("QUEST_WATCH_POPUP_CLICK_TO_VIEW", "Click to view quest"))
        box.bottomText:Show()
        box.topText:SetPoint("TOP", box, "TOP", 0, -4)
        box.questName:SetPoint("TOP", box, "TOP", 0, -24)
        box.flash:Hide()
    end
    box.topText:SetPoint("LEFT", box.iconBg, "RIGHT", -6, 0)
    box.topText:SetPoint("RIGHT", box, "RIGHT", -8, 0)
    box.questName:SetPoint("LEFT", box.iconBg, "RIGHT", -6, 0)
    box.questName:SetPoint("RIGHT", box, "RIGHT", -8, 0)
    box.questName:SetText(title or ("#" .. popup.questID))
    return fresh
end

-- Lays the pop-ups out from `top` down and returns the height they take.
local function layoutPopups(pad, top)
    local shown = 0
    for _, popup in ipairs(popups) do
        shown = shown + 1
        local box = acquirePopup(shown)
        local fresh = fillPopup(box, popup)
        box.baseLeft = pad + POPUP_ICON_HANG
        -- The corners hang 4 px outside the box; keep them clear of the window border.
        box.baseRight = pad + 8
        box.baseY = -(top + (shown - 1) * POPUP_CELL + POPUP_TOP)
        box:Show()
        if fresh then
            box.flash:Hide()
            box.shine:Hide()
            box.iconShine:Hide()
            box.slideTime = 0
            box:SetAlpha(0)
            placePopup(box, -POPUP_DROP)
            box:SetScript("OnUpdate", slideUpdate)
        elseif not box:GetScript("OnUpdate") then
            placePopup(box)
        end
    end
    for index = shown + 1, #popupBoxes do
        local box = popupBoxes[index]
        box.questID = nil
        box:SetScript("OnUpdate", nil)
        box.flash:Hide()
        box:Hide()
    end
    return shown * POPUP_CELL
end

local function onPopupMessage(prefix, message, _, sender)
    if prefix ~= POPUP_PREFIX or sender ~= UnitName("player") then return end
    local command, id, title = message:match("^(%u+)%s*(%d*)%s*(.-)%s*$")
    local questID = tonumber(id)
    if not command or not questID then return end

    if command == "CLEAR" then
        if removePopup(questID) then OT.Refresh() end
        return
    end
    if command ~= "COMPLETE" and command ~= "OFFER" then return end

    local _, popup = findPopup(questID)
    local isNew = not popup
    if isNew then
        popup = { questID = questID }
        popups[#popups + 1] = popup
    end
    local becameComplete = command == "COMPLETE" and popup.kind ~= "COMPLETE"
    popup.kind = command
    if title ~= "" then popup.title = title end
    -- WatchFrameAutoQuest_AddPopUp expands the tracker, and only a completion plays the sound.
    if isNew or becameComplete then
        if OT.collapsed then setCollapsed(false) end
        if command == "COMPLETE" then PlaySoundFile(POPUP_SOUND) end
    end
    OT.Refresh()
end

-- A turned-in or abandoned quest takes its pop-up with it; so does accepting a discovered one.
local function prunePopups()
    local changed = false
    for index = #popups, 1, -1 do
        local popup = popups[index]
        local inLog = questLogIndexByID(popup.questID) ~= nil
        if inLog then popup.seen = true end
        if (popup.kind == "COMPLETE" and popup.seen and not inLog) or (popup.kind == "OFFER" and inLog) then
            table.remove(popups, index)
            changed = true
        end
    end
    if changed then OT.Refresh() end
end

local popupEvents = CreateFrame("Frame")
popupEvents:RegisterEvent("CHAT_MSG_ADDON")
popupEvents:RegisterEvent("QUEST_LOG_UPDATE")
popupEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
popupEvents:SetScript("OnEvent", function(_, event, ...)
    if event == "CHAT_MSG_ADDON" then
        onPopupMessage(...)
    elseif event == "QUEST_LOG_UPDATE" then
        prunePopups()
    else
        -- The list lives in memory; after a reload or a loading screen the server sends the open ones again.
        sendPopup("SYNC")
    end
end)

-- ============================================================================
-- LAYOUT
-- ============================================================================

-- The buttons the tracker must stop above: bag bar and micro menu, measured one by one because
-- DragonUI_BagButtonBar has no rect of its own and collapsing it hides all but the backpack.
local FLOOR_BUTTONS = {
    "MainMenuBarBackpackButton", "CharacterBag0Slot", "CharacterBag1Slot", "CharacterBag2Slot",
    "CharacterBag3Slot", "KeyRingButton", "CharacterMicroButton", "SpellbookMicroButton",
    "TalentMicroButton", "AchievementMicroButton", "QuestLogMicroButton", "SocialsMicroButton",
    "PVPMicroButton", "LFDMicroButton", "MainMenuMicroButton", "HelpMicroButton",
}

-- Only buttons the tracker actually sits above count; elsewhere it runs to the screen margin.
local function bagsFloor(scale)
    local left, right = anchor:GetLeft(), anchor:GetRight()
    if not (left and right) then return end
    local own = anchor:GetEffectiveScale()
    left, right = left * own, right * own
    local top
    for _, name in ipairs(FLOOR_BUTTONS) do
        local button = _G[name]
        if button and button:IsVisible() then
            local s = button:GetEffectiveScale()
            local bLeft, bRight, bTop = button:GetLeft(), button:GetRight(), button:GetTop()
            if bLeft and bRight and bTop and bLeft * s < right and bRight * s > left then
                top = math.max(top or 0, bTop * s)
            end
        end
    end
    if top then return (top + BAGS_GAP) / scale end
end

-- Measured off the edge the anchor pins, which stays put as the tracker grows, so the cut can't flip.
-- screenOnly: a height the player set is theirs to place; only the screen edge limits it.
local function screenRoom(least, screenOnly)
    local point, scale, top = anchor:GetPoint(1), anchor:GetEffectiveScale(), UIParent:GetTop()
    if not (point and top and scale and scale > 0) then return end
    -- The margin is in UI units (768 to the screen height), ~42 px at 1080p: too much for a frame
    -- the player is lining up with others, so a custom height may run to the screen edge itself.
    local margin = screenOnly and 0 or SCREEN_MARGIN
    local floor = margin / scale
    local ceiling = (top * UIParent:GetEffectiveScale() - margin) / scale
    if string.find(point, "TOP") then
        local edge = anchor:GetTop()
        if not edge then return end
        local bags = not screenOnly and bagsFloor(scale)
        -- Bags moved up level with the tracker would leave it no room; the screen bottom rules then.
        if bags and bags > floor and edge - bags >= least then floor = bags end
        return edge - floor
    elseif string.find(point, "BOTTOM") then
        local edge = anchor:GetBottom()
        return edge and ceiling - edge
    end
    local _, center = anchor:GetCenter()
    return center and 2 * math.min(center - floor, ceiling - center)
end

-- The last line top at or above an offset, so a refresh never leaves a half line at the top.
function OT.SnapOffset(offset)
    local best = 0
    for _, snap in ipairs(OT.snaps or {}) do
        if snap <= (offset or 0) + 0.5 then best = snap else break end
    end
    return best
end

-- The wheel moves whole text lines: a title or objective line, or one line of a wrapped one.
function OT.ScrollLines(count)
    local snaps = OT.snaps
    if not (snaps and #snaps > 1) then return end
    local current, index = OT.SnapOffset(scroll:GetVerticalScroll()), 1
    for i, snap in ipairs(snaps) do
        if snap == current then index = i break end
    end
    index = math.max(1, math.min(index + count, #snaps))
    OT.SetScroll(snaps[index])
end

-- Clamped to what overflows; the bar only shows when there is something to scroll to.
function OT.SetScroll(offset)
    if not scroll then return end
    local range = OT.scrollRange or 0
    offset = math.max(0, math.min(offset or 0, range))
    -- The clip ends under the last whole line in view; the panel keeps its size, the sliver stays empty.
    local view = OT.viewHeight or 1
    local clip = view
    if range > 0 and OT.lineEnds then
        for _, lineEnd in ipairs(OT.lineEnds) do
            if lineEnd - offset > view + 0.5 then break end
            if lineEnd > offset then clip = lineEnd - offset end
        end
    end
    scroll:SetHeight(math.max(clip, 1))
    scroll:UpdateScrollChildRect()
    scroll:SetVerticalScroll(offset)
    if range <= 0 then
        bar:Hide()
        return
    end
    local total = OT.contentHeight or 1
    bar:SetHeight(math.max(view, 1))
    local thumb = math.max(12, view * view / total)
    bar.thumb:SetHeight(thumb)
    bar.thumb:ClearAllPoints()
    bar.thumb:SetPoint("TOP", bar, "TOP", 0, -(offset / range) * (view - thumb))
    bar:Show()
end

function OT.Refresh()
    if not (frame and content and OT.enabled) then return end
    local blocks = collect()
    local width, lineWidth, wide = trackerMetrics()
    local size = fontSize()

    -- Nothing tracked means no tracker at all, header included -- WatchFrame hides its own header
    -- the same way once totalObjectives drops to zero.
    -- A pop-up keeps the tracker up on its own, as Cata's does.
    -- MediEvil: the window style is a docked panel that's always there (like the chat), so it stays up empty.
    if #blocks == 0 and not OT.editing and #popups == 0 and not windowStyle() then
        for _, block in ipairs(blockPool) do block:Hide() end
        frame:Hide()
        return
    end
    frame:Show()

    -- DASH_WIDTH the way WatchFrame_OnLoad takes it: from a dash rendered at the current font.
    local dashPath, _, dashFlags = measure:GetFont()
    measure:SetFont(dashPath, size, dashFlags)
    measure:SetText(QUEST_DASH)
    dashWidth = measure:GetStringWidth()

    refreshHeaderArt(#blocks, width, wide)

    local window, alpha = windowStyle()
    local pad = window and WINDOW_PAD or 0
    if window then
        frame:SetBackdrop(WINDOW_BACKDROP)
        local br, bgc, bb, er, eg, eb = OT.WindowColors()
        frame:SetBackdropColor(br, bgc, bb, alpha)
        frame:SetBackdropBorderColor(er, eg, eb, math.min(1, alpha + 0.2))
    else
        frame:SetBackdrop(nil)
    end
    -- Lined up with the quest titles, which start past the badge gutter.
    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", frame, "TOPLEFT", window and pad or GUTTER, -(pad + HEADER_DROP))
    header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -pad, -(pad + HEADER_DROP))
    -- The scroll area starts BADGE_LIFT above the first title so its badge isn't clipped.
    local top = pad + HEADER_DROP + header:GetHeight() + HEADER_GAP - BADGE_LIFT
    -- Window style: the rows start 2 px under the title bar (which ends at 4 + its height).
    if window then top = 4 + header:GetHeight() + WINDOW_PAD + HEADER_DROP - 2 + 2 end
    -- Pop-ups sit between the header and the rows, the way Cata stacks them at the tracker's top.
    local popupHeight = layoutPopups(pad, top)
    top = top + popupHeight
    local frameW = pad + GUTTER + width + pad

    -- One rendered line at this size, to count the lines inside a wrapped row.
    measure:SetText("Ag")
    local singleLine = math.max(measure:GetStringHeight(), 1)
    -- Stops for the wheel, and the bottom edge of every visual line for the clip.
    local snaps, ends = { 0 }, {}

    local shown, y, viewH = 0, BADGE_LIFT, 0
    for index = #timerBlocks, 1, -1 do timerBlocks[index] = nil end
    if not OT.collapsed then
        -- Every entry is laid out; what doesn't fit scrolls instead of being dropped.
        for _, data in ipairs(blocks) do
            shown = shown + 1
            local block = acquireBlock(shown)
            fillBlock(block, data, lineWidth, size, titleFontSize())
            block:ClearAllPoints()
            block:SetPoint("TOPLEFT", content, "TOPLEFT", GUTTER, -y)
            block:Show()
            if data.kind == "timer" then timerBlocks[#timerBlocks + 1] = block end
            -- A stop at the top of every visual line; a title's sits higher so its badge shows whole.
            for _, row in ipairs(block.rows) do
                local h = math.min(row.region:GetStringHeight(), row.height)
                local lines = math.max(1, math.floor(h / singleLine + 0.5))
                for i = 0, lines - 1 do
                    -- Rows overlap by `spacing`, so an objective's stop sits 1 px inside it (above
                    -- would show the line before's descenders); a title's sits BADGE_LIFT above it.
                    local lift = (row.title and i == 0) and BADGE_LIFT or -1
                    local lineTop = y + row.top + i * h / lines
                    local snap = lineTop - lift
                    if snap > snaps[#snaps] + 1 then snaps[#snaps + 1] = snap end
                    ends[#ends + 1] = lineTop + h / lines
                end
            end
            y = y + block:GetHeight() + QUEST_GAP
        end
        y = y - QUEST_GAP

        local least = top + MIN_ROOM
        local cap = customHeight()
        local room = screenRoom(least, cap ~= nil)
        -- A custom height holds the frame that tall, limited only by the screen edge; auto height
        -- also stops above the bag and micro buttons under it.
        local reserved = cap and (room and math.min(cap, room) or cap)
        local avail = reserved or room
        if avail and avail < least then avail = nil end
        local viewMax = avail and (avail - top - pad)
        viewH = viewMax and math.min(y, viewMax) or y
        if reserved then viewH = math.max(reserved - top - pad, viewH) end
        -- An empty window keeps a real size with auto height too (a custom height already holds it).
        if #blocks == 0 and not reserved then viewH = math.max(viewH, MIN_CUSTOM_HEIGHT - top - pad) end

        -- The furthest scroll lands on a line too: pad the bottom by the sliver it takes to get there.
        local range = y - viewH
        if range > 0.5 then
            for _, snap in ipairs(snaps) do
                if snap >= range - 0.5 then
                    y = y + (snap - range)
                    break
                end
            end
        end
        range = y - viewH
        for index = #snaps, 1, -1 do
            if snaps[index] > range + 0.5 then snaps[index] = nil end
        end
    end
    OT.snaps = snaps
    table.sort(ends)
    OT.lineEnds = ends
    for index = shown + 1, #blockPool do
        blockPool[index]:Hide()
        releaseBlockPOI(blockPool[index])
    end
    syncItems()

    -- The frame itself has to follow the CVar too: leaving it at the narrow width while the header
    -- art and the line budget grew is what pushed the title off to one side in wide mode.
    content:SetSize(GUTTER + width, math.max(y, 1))
    local height
    if OT.collapsed then
        scroll:Hide()
        bar:Hide()
        height = pad + HEADER_DROP + header:GetHeight() + pad
        if popupHeight > 0 then height = top + pad end
    else
        scroll:ClearAllPoints()
        scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", pad, -top)
        scroll:SetSize(GUTTER + width, math.max(viewH, 1))
        scroll:Show()
        OT.scrollRange = math.max(0, y - viewH)
        OT.viewHeight, OT.contentHeight = viewH, y
        OT.SetScroll(OT.SnapOffset(scroll:GetVerticalScroll()))
        height = top + viewH + pad
    end
    -- Only the always-there window reaches this empty; say so instead of a blank panel.
    if #blocks == 0 and not OT.collapsed and popupHeight == 0 then
        OT.emptyText:SetText(popupText("MEDIEVIL_TRACKER_EMPTY", "No objectives tracked"))
        OT.emptyText:ClearAllPoints()
        OT.emptyText:SetPoint("CENTER", scroll, "CENTER", 0, 0)
        OT.emptyText:Show()
    else
        OT.emptyText:Hide()
    end
    frame:SetSize(frameW, height)
    -- The anchor is the drag surface, so it has to cover the tracker.
    anchor:SetSize(frameW, height)
    syncFadeHoverFrames()
end

-- Selecting a quest on the map lights its badge here too; only the badge restyles.
QP.RegisterFocusListener(function(questID)
    for _, block in ipairs(blockPool) do
        if block.badge:IsShown() then
            QP.SetSelected(block.badge, block.questID ~= nil and block.questID == questID)
        end
    end
    for button in pairs(borrowed) do cropBorrowed(button) end
end)

-- ============================================================================
-- BUILD
-- ============================================================================

local function build()
    if frame then return end

    -- The anchor: empty, above everything, mouse off until the editor turns it on. Nothing of the
    -- tracker lives on it, so in editor mode there is no child button left to steal a drag.
    anchor = CreateFrame("Frame", "DragonUI_QuestTrackerFrame", UIParent)
    anchor:SetSize(CONTAINER_W, 32)
    anchor:SetFrameStrata("FULLSCREEN")
    anchor:SetFrameLevel(100)
    anchor:EnableMouse(false)
    anchor:SetMovable(false)
    anchor:RegisterForDrag("LeftButton")
    anchor:SetScript("OnDragStart", function(self)
        self:StartMoving()
        if addon.selectedEditorFrame ~= self and addon.SelectEditorFrame then
            addon.SelectEditorFrame(self)
        end
        if addon.ClearSelectionTint then addon.ClearSelectionTint(self) end
    end)
    anchor:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        if addon.ApplySelectionTint then addon.ApplySelectionTint(self) end
        savePosition()
        -- How many entries fit on screen depends on where it was dropped.
        OT.Refresh()
    end)
    anchor:SetScript("OnMouseDown", function(self, button)
        if button == "LeftButton" and addon.SelectEditorFrame then addon.SelectEditorFrame(self) end
    end)

    if addon.AddNineslice then
        addon.AddNineslice(anchor)
        addon.SetNinesliceState(anchor, false)
        addon.HideNineslice(anchor)
        anchor.editorTexture = anchor.NineSlice and anchor.NineSlice.Center
    end
    anchor.editorText = anchor:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    anchor.editorText:SetPoint("CENTER", anchor, "CENTER", 0, 0)
    anchor.editorText:SetText(addon.L["Quest Tracker"])
    anchor.editorText:Hide()

    -- The tracker proper, at WatchFrame's own strata so the addon's panels draw over it.
    frame = CreateFrame("Frame", "DragonUIObjectiveTracker", anchor)
    frame:SetSize(CONTAINER_W, 32)
    frame:SetFrameStrata("LOW")
    frame:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", 0, 0)
    frame:Hide()

    header = CreateFrame("Frame", nil, frame)
    header:SetHeight(16)
    header:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -HEADER_DROP)
    header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER_DROP)

    header.background = frame:CreateTexture(nil, "BACKGROUND")

    -- Lined up with the quest titles, not with the badges hanging left of them.
    header.text = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header.text:SetPoint("TOPLEFT", header, "TOPLEFT", 0, 0)
    header.text:SetTextColor(1, 0.82, 0)

    header.toggle = CreateFrame("Button", nil, header)
    header.toggle:SetPoint("TOPRIGHT", header, "TOPRIGHT", BUTTON_INSET, 1)
    local rock = addon._dir .. "UI\\ui-background-rock"
    header.toggle:SetNormalTexture(rock)
    header.toggle:SetPushedTexture(rock)
    header.toggle:SetHighlightTexture(rock)
    header.toggle:SetScript("OnClick", function()
        setCollapsed(not OT.collapsed)
        OT.Refresh()
    end)

    -- Rows live in a clipped scroll area, so a long list scrolls instead of running off screen.
    scroll = CreateFrame("ScrollFrame", nil, frame)
    content = CreateFrame("Frame", nil, scroll)
    content:SetSize(CONTAINER_W, 1)
    scroll:SetScrollChild(content)

    -- Hint line for the empty window (window style keeps the tracker up with nothing tracked).
    OT.emptyText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    OT.emptyText:Hide()
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        OT.ScrollLines(-delta * SCROLL_LINES)
    end)

    bar = CreateFrame("Frame", nil, frame)
    bar:SetWidth(BAR_W)
    -- Top only: the clip's height changes with the scroll position, the bar spans the whole view.
    bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 2, 0)
    bar.track = bar:CreateTexture(nil, "BACKGROUND")
    bar.track:SetAllPoints(bar)
    bar.track:SetTexture(1, 1, 1, 0.12)
    bar.thumb = bar:CreateTexture(nil, "ARTWORK")
    bar.thumb:SetWidth(BAR_W)
    bar.thumb:SetTexture(0.45, 0.65, 1, 0.8)
    bar:Hide()

    measure = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    measure:Hide()

    local sinceTick = 0
    frame:SetScript("OnUpdate", function(_, elapsed)
        sinceTick = sinceTick + elapsed
        if sinceTick < 1 then return end
        sinceTick = 0
        tickTimers()
    end)

    local events = CreateFrame("Frame")
    events:RegisterEvent("QUEST_LOG_UPDATE")
    events:RegisterEvent("QUEST_WATCH_UPDATE")
    events:RegisterEvent("TRACKED_ACHIEVEMENT_UPDATE")
    events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    events:RegisterEvent("PLAYER_MONEY")
    -- Quest Colours are relative to the player's level.
    events:RegisterEvent("PLAYER_LEVEL_UP")
    -- Both of these WatchFrame registers too: a loading screen rebuilds the rows, and a resolution
    -- change moves the anchor. PLAYER_LOGIN alone misses every zone-in after the first.
    events:RegisterEvent("PLAYER_ENTERING_WORLD")
    events:RegisterEvent("DISPLAY_SIZE_CHANGED")
    -- Badge numbers follow whichever map is set; never SetMapToCurrentZone from here, that would
    -- drive WorldMapFrame_UpdateMap from our own execution and block the blob frame in combat.
    events:RegisterEvent("WORLD_MAP_UPDATE")
    events:RegisterEvent("QUEST_POI_UPDATE")
    events:SetScript("OnEvent", OT.Refresh)

    if WatchFrame_Update then hooksecurefunc("WatchFrame_Update", afterWatchFrameUpdate) end
    -- The map's own pick reaches the tracker's buttons too (WorldMapFrame_SelectQuestFrame).
    for _, name in ipairs({ "QuestPOI_SelectButton", "QuestPOI_DeselectButton" }) do
        hooksecurefunc(name, function(button)
            if button and borrowed[button] then cropBorrowed(button) end
        end)
    end

    -- The borrowed POI carries Blizzard's OnClick, so the focus and the pulse hang off the call it
    -- ends in. Catches their quest log's Show Map button and their own tracker for free.
    if WorldMap_OpenToQuest then
        hooksecurefunc("WorldMap_OpenToQuest", function(questID)
            QP.SetFocus(questID)
            local worldMap = addon.WorldMap
            if worldMap and worldMap.FlashQuestPOI then worldMap.FlashQuestPOI(questID) end
        end)
    end

    -- The options panel calls this straight through when the "wider quest tracker" box is flipped.
    if WatchFrame_SetWidth then
        hooksecurefunc("WatchFrame_SetWidth", function() OT.Refresh() end)
    end

    -- Tracking from the quest log or the achievement UI fires nothing we can listen for on this
    -- client, so the calls themselves are the signal.
    for _, name in ipairs({ "AddQuestWatch", "RemoveQuestWatch",
                            "AddTrackedAchievement", "RemoveTrackedAchievement" }) do
        if _G[name] then hooksecurefunc(name, function() OT.Refresh() end) end
    end
end

-- FIX: Blizzard hangs its tracker from the minimap's bottom edge down to the screen's. With the minimap
-- low on the screen nothing fits, and a quest that doesn't fit never gets its item button. While it is
-- invisible it hangs from the top of the screen instead. The client resizes (and rebuilds) it on its
-- own later pass, so the buttons stay untainted and clickable in combat.
local pinning
local function pinBlizzardTracker(self, point, _, _, x)
    if pinning or not OT.silenced or point ~= "TOPRIGHT" then return end
    pinning = true
    self:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", type(x) == "number" and x or 0, 0)
    pinning = nil
end
-- END FIX

-- Invisible, not mute: WatchFrame_Update has to keep running from Blizzard's own events or the POI
-- buttons the rows borrow are never built, and calling it ourselves would build them tainted.
local function silenceBlizzardTracker()
    if not WatchFrame or OT.silenced then return end
    OT.silenced = true
    OT.watchMouse = WatchFrame:IsMouseEnabled()
    WatchFrame:SetAlpha(0)
    WatchFrame:EnableMouse(false)
    if not OT.pinHooked then
        OT.pinHooked = true
        hooksecurefunc(WatchFrame, "SetPoint", pinBlizzardTracker)
    end
    UIParent_ManageFramePositions()
    -- Rows a re-enable inherits would otherwise take clicks until Blizzard's next pass mutes them.
    muteRows(WatchFrameLines)
end

-- Turning the module off has to hand the player back a working tracker, POI buttons included.
local function restoreBlizzardTracker()
    if not WatchFrame or not OT.silenced then return end
    OT.silenced = nil
    for _, block in ipairs(blockPool) do releaseBlockPOI(block) end
    -- Given back hidden like the POIs; Blizzard's next pass re-anchors and re-shows the live ones.
    for button in pairs(itemOwner) do
        itemOwner[button] = nil
        button:SetParent(WatchFrameLines)
        button:ClearAllPoints()
        button:Hide()
    end
    unmuteRows()
    WatchFrame:SetAlpha(1)
    WatchFrame:EnableMouse(OT.watchMouse and true or false)
    UIParent_ManageFramePositions()
end

-- The old module's own maths, kept so a position saved by either lands in the same place: measured
-- off the edges rather than GetPoint, which reads back scale-skewed, and rounded.
savePosition = function()
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    if not (config and anchor and anchor:GetRight()) then return end
    local x = math.floor(anchor:GetRight() - UIParent:GetRight() + 0.5)
    local y = math.floor(anchor:GetTop() - UIParent:GetTop() + 0.5)
    config.anchor, config.x, config.y = "TOPRIGHT", x, y
    anchor:ClearAllPoints()
    anchor:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", x, y)
    -- Only legal while the frame is movable, and leaving the editor clears that before this runs.
    if anchor:IsMovable() then anchor:SetUserPlaced(false) end
end

function OT.Place()
    if not anchor then return end
    local x, y, point = -210, -255, "TOPRIGHT"
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    if config then x, y, point = config.x or x, config.y or y, config.anchor or point end
    anchor:ClearAllPoints()
    anchor:SetPoint(point, UIParent, point, x, y)
end

-- The old module needed a hit-rect proxy because WatchFrame was padded to 600px; ours is exactly
-- the content, so the frame itself is the hover target.
local function registerFade()
    if not (addon.VisibilityFade and frame) or OT.faded then return end
    OT.faded = true
    addon.VisibilityFade.Register("questtracker", frame, {
        dbTable = function()
            if not addon:IsModuleEnabled("questtracker") then return nil end
            return addon.db and addon.db.profile and addon.db.profile.questtracker
        end,
        hoverFrames = { frame },
        enableMouse = false,
        clickThrough = true,
        mouseSafeInCombat = true,
    })
end

-- Rows and badges are buttons sitting on the frame, so they steal its OnEnter unless the engine
-- knows about them too. Re-fed after every paint because the pool grows.
syncFadeHoverFrames = function()
    if not (addon.VisibilityFade and addon.VisibilityFade.AddHoverFrames) then return end
    local found = {}
    for _, block in ipairs(blockPool) do
        found[#found + 1] = block
        if block.badge then found[#found + 1] = block.badge end
        if block.banner then found[#found + 1] = block.banner end
        if block.poi then found[#found + 1] = block.poi end
    end
    for button in pairs(itemOwner) do found[#found + 1] = button end
    if header then found[#found + 1] = header.toggle end
    if #found > 0 then addon.VisibilityFade.AddHoverFrames("questtracker", found) end
end

function OT.Enable()
    build()
    silenceBlizzardTracker()
    OT.enabled = true
    local config = addon.db and addon.db.profile and addon.db.profile.questtracker
    OT.collapsed = config and config.collapsed or nil
    OT.Place()
    OT.Refresh()
    registerFade()
    if addon.VisibilityFade then addon.VisibilityFade.Update("questtracker") end
end

function OT.Disable()
    OT.enabled = nil
    if frame then frame:Hide() end
    if addon.VisibilityFade and addon.VisibilityFade.Reset then
        addon.VisibilityFade.Reset("questtracker", 1)
    end
    restoreBlizzardTracker()
end

OT.Preview, OT.HidePreview = OT.Enable, OT.Disable

-- ============================================================================
-- MODULE
-- ============================================================================

local TrackerModule = { initialized = false, applied = false }
addon.ObjectiveTrackerModule = TrackerModule
-- The options panel and the module registry both reach for this name; the old module owned it.
addon.QuestTrackerModule = TrackerModule

-- What the visibility toggles in the options panel call. Without it their callback was a no-op and
-- the fade engine only picked the change up on the next hover or reload.
function TrackerModule:SyncHoverVisibility()
    if addon.VisibilityFade then addon.VisibilityFade.Update("questtracker") end
end

-- Registered under the id the options panel, the module list and the position presets already use.
if addon.RegisterModule then
    addon:RegisterModule("questtracker", TrackerModule,
        addon.L["Quest Tracker"],
        addon.L["Quest tracker positioning and styling"],
        { lifecyclePrefix = "QuestTracker", loadOnce = true })
end

-- core/api.lua maps the questtracker module to this name.
function addon.RefreshQuestTracker()
    if addon:IsModuleEnabled("questtracker") then
        TrackerModule.applied = true
        OT.Enable()
    else
        TrackerModule.applied = false
        OT.Disable()
    end
end

local function registerEditor()
    if not (addon.RegisterEditableFrame and frame) then return end
    addon:RegisterEditableFrame({
        name = "questtracker",
        frame = anchor,
        configPath = nil, -- saved by the anchor's OnDragStop
        -- Held visible while positioning even with nothing tracked, or there is nothing to grab.
        showTest = function()
            OT.editing = true
            anchor:SetMovable(true)
            anchor:EnableMouse(true)
            -- The fade engine may have it hidden; positioning something invisible is no good.
            if addon.VisibilityFade and addon.VisibilityFade.Reset then
                addon.VisibilityFade.Reset("questtracker", 1)
            end
            OT.Refresh()
        end,
        hideTest = function()
            OT.editing = nil
            anchor:SetMovable(false)
            anchor:EnableMouse(false)
            OT.Refresh()
            if addon.VisibilityFade then addon.VisibilityFade.Update("questtracker") end
        end,
        onShow = function() anchor:SetClampedToScreen(true) end,
        onNudge = function() savePosition() end,
        resetPosition = function()
            local config = addon.db and addon.db.profile and addon.db.profile.questtracker
            local defaults = addon.defaults and addon.defaults.profile.questtracker
            if not (config and defaults) then return end
            config.anchor, config.x, config.y = defaults.anchor, defaults.x, defaults.y
            OT.Place()
        end,
        isDefaultPosition = function()
            local config = addon.db and addon.db.profile and addon.db.profile.questtracker
            local defaults = addon.defaults and addon.defaults.profile.questtracker
            if not (config and defaults) then return true end
            return (config.anchor or defaults.anchor) == defaults.anchor
                and math.abs((config.x or defaults.x) - defaults.x) <= 1
                and math.abs((config.y or defaults.y) - defaults.y) <= 1
        end,
        onHide = function()
            anchor:SetClampedToScreen(false)
            savePosition()
        end,
        module = TrackerModule,
    })
end

-- ============================================================================
-- SOUNDS
-- ============================================================================

-- Questie's three levels: an objective's count goes up, an objective is finished, the quest can be
-- handed in. PlaySound takes SoundEntries names, so these are the client's own sounds.
local SOUND_NAMES = {
    quest_complete = "QUESTCOMPLETED",          -- iQuestComplete.wav
    objective = "igBonusBarOpen",               -- iQuestUpdate.wav
    quest_added = "QUESTADDED",                 -- iQuestActivate.wav
    peon = "B_PeonBuildingComplete1",           -- "Work complete!"
    auction = "AuctionWindowOpen",
    map_ping = "MapPing",
    simon = "SimonGame_LargeBlueTree",
    simon_small = "SimonGame_SmallBlueTree",
    war_drums = "Event_Wardrum_Ogre",
    boat = "BoatDockingWarning",
}
OT.SoundNames = SOUND_NAMES

-- "My race's voice": each race's /congratulate line (EmotesTextSound, emote 26), male then female,
-- keyed by UnitRace's file name. Generated from Patch-Z/HD base DBCs by
-- Decompiled Client\quest-banners\gen-race-congrats.js; re-run it when race voices change.
local RACE_CONGRATS = {
    Human = { "Human Male Vocal 18 (Congratula", "Human Female Vocal 18 (Congratu" },
    Orc = { "Orc Male Vocal 18 (Congratulati", "Orc Female Vocal 18 (Congratula" },
    Dwarf = { "Dwarf Male Vocal 18 (Congratula", "Dwarf Female Vocal 18 (Congratu" },
    NightElf = { "NightElf Male Vocal 18 (Congrat", "NightElf Female Vocal 18 (Congr" }, -- Night Elf
    Scourge = { "Undead Male Vocal 18 (Congratul", "Undead Female Vocal 18 (Congrat" }, -- Undead
    Tauren = { "Tauren Male Vocal 18 (Congratul", "Tauren Female Vocal 18 (Congrat" },
    Gnome = { "Gnome Male Vocal 18 (Congratula", "Gnome Female Vocal 18 (Congratu" },
    Troll = { "Troll Male Vocal 18 (Congratula", "Troll Female Vocal 18 (Congratu" },
    Goblin = { "TextEmote Goblin Male CONGRATULATE", "TextEmote Goblin Female CONGRATULATE" },
    BloodElf = { "BloodElfMaleVocalCongratulate", "BloodElfFemaleVocalCongratulate" }, -- Blood Elf
    Draenei = { "DraeneiMaleVocalCongratulate", "DraeneiFemaleVocalCongratulate" },
    FelOrc = { "TextEmote Void Elf Male CONGRATULATE", "TextEmote Void Elf Female CONGRATULATE" }, -- Void Elf
    Naga_ = { "TextEmote Vulpera Male CONGRATULATE", "TextEmote Vulpera Female CONGRATULATE" }, -- Vulpera
    Broken = { "TextEmote Nightborne Male CONGRATULATE", "TextEmote Nightborne Female CONGRATULATE" }, -- Nightborne
    ZandalariTroll = { "TextEmote Zandalari Male CONGRATULATE", "TextEmote Zandalari Female CONGRATULATE" }, -- Zandalari Troll
    Worgen = { "TextEmote WoM CONGRATULATE", "TextEmote WoF CONGRATULATE" },
    Eredar = { "TextEmote Eredar Male CONGRATULATE", "TextEmote Eredar Female CONGRATULATE" }, -- Man'ari Eredar
    PandarenHorde = { "TextEmote PaM CONGRATULATE", "TextEmote PaF CONGRATULATE" }, -- Pandaren
    Taunka = { "TextEmote Lightforged Male CONGRATULATE", "TextEmote Lightforged Female CONGRATULATE" }, -- Lightforged
    PandarenAlliance = { "TextEmote PaM CONGRATULATE", "TextEmote PaF CONGRATULATE" }, -- Pandaren
    DarkIronDwarf = { "TextEmote Dark Iron Male CONGRATULATE", "TextEmote Dark Iron Female CONGRATULATE" }, -- Dark Iron Dwarf
    Vrykul = { "TextEmote GiM CONGRATULATE", "TextEmote GiF CONGRATULATE" },
}

local function playSoundChoice(key)
    if not key or key == "none" then return end
    if key == "race" then
        local _, file = UnitRace("player")
        local voice = file and RACE_CONGRATS[file]
        if voice then PlaySound(UnitSex("player") == 3 and voice[2] or voice[1]) end
    elseif key == "bell" then
        PlaySound(UnitFactionGroup("player") == "Alliance" and "BellTollAlliance" or "BellTollHorde")
    elseif SOUND_NAMES[key] then
        PlaySound(SOUND_NAMES[key])
    end
end
OT.PlaySoundChoice = playSoundChoice

local function soundConfig()
    return addon.db and addon.db.profile and addon.db.profile.questtracker
end

local function playLevel(level)
    local config = soundConfig()
    if config and config["sound_" .. level] then playSoundChoice(config["sound_" .. level .. "_choice"]) end
end

-- Progress and objective sounds wait half a second and play once (the higher level wins), so a pull
-- of five kills is one sound; a quest finishing plays at once and drops whatever was waiting.
local LEVELS = { "progress", "objective" }
local pendingLevel, pendingWait = 0, nil
local soundTimer = CreateFrame("Frame")
soundTimer:Hide()
soundTimer:SetScript("OnUpdate", function(self, elapsed)
    pendingWait = (pendingWait or 0) - elapsed
    if pendingWait > 0 then return end
    local level = pendingLevel
    pendingLevel, pendingWait = 0, nil
    self:Hide()
    if LEVELS[level] then playLevel(LEVELS[level]) end
end)

local soundState, soundReady = {}, false

-- Every quest in the log against the last scan. A new quest only gets remembered; nothing plays on
-- the first scan after login.
local function scanQuestSounds()
    local config = soundConfig()
    if not (OT.enabled and config and (config.sound_progress or config.sound_objective or config.sound_quest)) then
        for id in pairs(soundState) do soundState[id] = nil end
        soundReady = false
        return
    end
    local seen, questDone, best = {}, false, 0
    for index = 1, GetNumQuestLogEntries() do
        local _, _, _, _, isHeader, _, isComplete, _, questID = GetQuestLogTitle(index)
        if not isHeader and questID then
            seen[questID] = true
            local complete = isComplete == 1
            local objectives = {}
            for i = 1, GetNumQuestLeaderBoards(index) do
                local text, _, finished = GetQuestLogLeaderBoard(i, index)
                local have = tonumber(text and string.match(text, "(%d+)%s*/%s*%d+")) or 0
                objectives[i] = { have = have, finished = finished and true or false }
            end
            local old = soundState[questID]
            if soundReady and old then
                if complete and not old.complete then
                    questDone = true
                elseif not complete then
                    for i, now in ipairs(objectives) do
                        local before = old.objectives[i]
                        if before then
                            if now.finished and not before.finished then
                                best = math.max(best, 2)
                            elseif now.have > before.have then
                                best = math.max(best, 1)
                            end
                        end
                    end
                end
            end
            soundState[questID] = { complete = complete, objectives = objectives }
        end
    end
    for id in pairs(soundState) do
        if not seen[id] then soundState[id] = nil end
    end
    soundReady = true

    if questDone and config.sound_quest then
        pendingLevel, pendingWait = 0, nil
        soundTimer:Hide()
        playLevel("quest")
        return
    elseif questDone then
        best = math.max(best, 2)
    end
    if best > 0 then
        pendingLevel = math.max(pendingLevel, best)
        pendingWait = 0.5
        soundTimer:Show()
    end
end

local soundEvents = CreateFrame("Frame")
soundEvents:RegisterEvent("QUEST_LOG_UPDATE")
soundEvents:SetScript("OnEvent", scanQuestSounds)

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    build()
    registerEditor()
    TrackerModule.initialized = true
    addon.RefreshQuestTracker()
end)
