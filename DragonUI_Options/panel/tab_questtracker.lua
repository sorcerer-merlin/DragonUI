-- Copyright (c) 2026 NeticSoul. Licensed under the MIT License; see LICENSE.

--[[
================================================================================
DragonUI Options Panel - Quest Tracker Tab
================================================================================
Quest tracker position and behavior.
================================================================================
]]

local addon = DragonUI
if not addon then return end

local LO = addon.LO
local C = addon.PanelControls
local Panel = addon.OptionsPanel

-- ============================================================================
-- QUEST TRACKER TAB BUILDER
-- ============================================================================

local function RefreshQT()
    if addon.RefreshQuestTracker then addon.RefreshQuestTracker() end
end

local function BuildQuesttrackerTab(scroll)
    local section = C:AddSection(scroll, LO["Quest Tracker"])

    C:AddDescription(section, LO["Position and display settings for the objective tracker."])

    C:AddToggle(section, {
        label = LO["Show Header Background"],
        desc = LO["Show/hide the decorative header background texture."],
        getFunc = function()
            return C:GetDBValue("questtracker.show_header") ~= false
        end,
        setFunc = function(val)
            C:SetDBValue("questtracker.show_header", val)
            RefreshQT()
        end,
    })

    C:AddToggle(section, {
        label = LO["Window Style"],
        desc = LO["Draw the tracker on a panel with a border instead of straight over the game world."],
        dbPath = "questtracker.window",
        callback = function()
            RefreshQT()
            Panel:SelectTab("questtracker")
        end,
    })

    C:AddSlider(section, {
        label = LO["Window Opacity"],
        desc = LO["How solid the tracker's panel is."],
        dbPath = "questtracker.window_alpha",
        min = 0.1, max = 1.0, step = 0.05,
        width = 200,
        disabled = function()
            return C:GetDBValue("questtracker.window") ~= true
        end,
        callback = function()
            RefreshQT()
            -- The chat's Tracker Window style shares this opacity.
            if addon.ApplyChatStyle then addon.ApplyChatStyle() end
        end,
    })

    -- MediEvil: Blue (the interface theme) or the player's class colour; the chat follows, like the opacity.
    C:AddDropdown(section, {
        label = LO["Window Colour"],
        desc = LO["Panel border, background and title bar colour, shared with the chat's Tracker Window style."],
        values = {
            blue = LO["Blue"],
            class = LO["Class Colour"],
        },
        dbPath = "questtracker.window_color",
        disabled = function()
            return C:GetDBValue("questtracker.window") ~= true
        end,
        callback = function()
            RefreshQT()
            if addon.ApplyChatStyle then addon.ApplyChatStyle() end
        end,
    })

    -- Blizzard's own "Wider Objective Tracker" CVar. Only the CVar: our layout reads it directly, and
    -- calling WatchFrame_SetWidth from here would run WatchFrame_Update tainted (item buttons, POIs).
    C:AddToggle(section, {
        label = LO["Wider Tracker"],
        desc = LO["Use Blizzard's wider objective tracker (same as Interface Options > Objectives)."],
        getFunc = function()
            return GetCVar("watchFrameWidth") == "1"
        end,
        setFunc = function(val)
            SetCVar("watchFrameWidth", val and "1" or "0")
            RefreshQT()
        end,
    })

    C:AddToggle(section, {
        label = LO["Custom Width"],
        desc = LO["Set the tracker's width yourself instead of Blizzard's two sizes. A wider tracker fits more on each line, which helps at small heights."],
        dbPath = "questtracker.custom_width",
        callback = function()
            RefreshQT()
            Panel:SelectTab("questtracker")
        end,
    })

    C:AddSlider(section, {
        label = LO["Width"],
        desc = LO["Width of the quest tracker's text column."],
        dbPath = "questtracker.width",
        min = 150, max = 600, step = 5,
        width = 200,
        disabled = function()
            return C:GetDBValue("questtracker.custom_width") ~= true
        end,
        callback = RefreshQT,
    })

    C:AddToggle(section, {
        label = LO["Full Word Wrap"],
        desc = LO["Let long quest titles and objectives wrap onto as many lines as they need, instead of stopping at two."],
        dbPath = "questtracker.full_wrap",
        callback = RefreshQT,
    })

    C:AddToggle(section, {
        label = LO["Quest Colours"],
        desc = LO["Colour quest titles by difficulty, finished objectives green and failed quests red."],
        dbPath = "questtracker.colors",
        callback = RefreshQT,
    })

    C:AddToggle(section, {
        label = LO["Quest Tags"],
        desc = LO["Show level and type before quest titles: [15D] dungeon, [70R] raid, [10+] elite, [5G3] group of 3, [70P] PvP, [80H] heroic, [77Y] daily."],
        dbPath = "questtracker.tags",
        callback = RefreshQT,
    })

    C:AddToggle(section, {
        label = LO["Quest Banners"],
        desc = LO["Show the quest marks used over NPCs: yellow ? (blue for dailies) when a quest is ready to hand in, grey ? for open quests that have no number on the current map. Open quests on the map keep their number."],
        dbPath = "questtracker.banners",
        callback = RefreshQT,
    })

    C:AddToggle(section, {
        label = LO["Show Finished Objectives"],
        desc = LO["Keep objectives you have finished in the list instead of removing them."],
        dbPath = "questtracker.show_done",
        callback = RefreshQT,
    })

    C:AddSlider(section, {
        label = LO["Title Font Size"],
        desc = LO["Font size for quest and achievement titles."],
        dbPath = "questtracker.title_font_size",
        min = 8, max = 20, step = 1,
        width = 200,
        callback = RefreshQT,
    })

    C:AddSlider(section, {
        label = LO["Objective Font Size"],
        desc = LO["Font size for objective lines."],
        dbPath = "questtracker.font_size",
        min = 8, max = 18, step = 1,
        width = 200,
        callback = RefreshQT,
    })

    C:AddToggle(section, {
        label = LO["Custom Height"],
        desc = LO["Limit the tracker to a fixed height. When off, it stops above the bags. Quests that don't fit scroll with the mouse wheel."],
        getFunc = function()
            return C:GetDBValue("questtracker.custom_height") == true
        end,
        setFunc = function(val)
            C:SetDBValue("questtracker.custom_height", val)
        end,
        callback = function()
            RefreshQT()
            Panel:SelectTab("questtracker")
        end,
    })

    C:AddSlider(section, {
        label = LO["Height"],
        desc = LO["Maximum height of the quest tracker."],
        dbPath = "questtracker.height",
        min = 150, max = 1000, step = 10,
        width = 200,
        disabled = function()
            return C:GetDBValue("questtracker.custom_height") ~= true
        end,
        callback = RefreshQT,
    })

    -- Sounds: a toggle and a picker per level; picking a sound plays it.
    C:AddHeading(section, LO["Sounds"])
    local soundChoices = {
        quest_complete = LO["Quest Complete (game)"],
        objective = LO["Objective Update (game)"],
        quest_added = LO["Quest Accepted (game)"],
        peon = LO["Peon: Work Complete"],
        race = LO["My Race's Voice"],
        auction = LO["Auction Window Open"],
        map_ping = LO["Map Ping"],
        simon = LO["Simon Chime"],
        simon_small = LO["Simon Chime (Small)"],
        bell = LO["Bell Toll (My Faction)"],
        war_drums = LO["War Drums"],
        boat = LO["Boat Docking Bell"],
    }
    local function preview(key)
        local tracker = addon.ObjectiveTracker
        if tracker and tracker.PlaySoundChoice then tracker.PlaySoundChoice(key) end
    end
    local levels = {
        { key = "progress", label = LO["Objective Progress"], desc = LO["Play a sound when an objective's count goes up (3/8, 4/8...)."] },
        { key = "objective", label = LO["Objective Complete"], desc = LO["Play a sound when an objective is finished."] },
        { key = "quest", label = LO["Quest Complete"], desc = LO["Play a sound when a quest is ready to hand in."] },
    }
    for _, level in ipairs(levels) do
        local path = "questtracker.sound_" .. level.key
        C:AddToggle(section, {
            label = level.label,
            desc = level.desc,
            dbPath = path,
            callback = function() Panel:SelectTab("questtracker") end,
        })
        C:AddDropdown(section, {
            label = LO["Sound"],
            dbPath = path .. "_choice",
            values = soundChoices,
            width = 220,
            disabled = function() return C:GetDBValue(path) ~= true end,
            callback = preview,
        })
    end

    C:AddHeading(section, LO["Visibility"])
    C:AddVisibilityFadeToggles(section, {
        dbPrefix = "questtracker",
        hoverDesc = LO["Fade the quest tracker until you hover over it."],
        combatDesc = LO["Fade the quest tracker until you enter combat."],
        hideInCombat = true,
        hideInCombatDesc = LO["Hide the quest tracker while in combat."],
        callback = function()
            if addon.QuestTrackerModule and addon.QuestTrackerModule.SyncHoverVisibility then
                addon.QuestTrackerModule:SyncHoverVisibility()
            end
        end,
    })
end

-- Register the tab
Panel:RegisterTab("questtracker", LO["Quest Tracker"], BuildQuesttrackerTab, 10)
