-- MediEvil: talent advice. Pick a spec and Questing or Dungeons in the Talent Builds menu: the talents to take next get a
-- blue glow with the number of points, and "Fill in my points" stages them. Nothing is learned until Apply Changes.
-- The builds are the character boost's own (Patch-Y, FrameXML/TalentBuilds.lua). Without that file none of this shows.
-- The choice is saved per character and talent spec; glyph_advice.lua uses it too. Hunter pets have one build per pet family type, so nothing to pick.

local addon = select(2, ...)
local TM = addon.TalentModule
local ns = TM.ns
local L = addon.L

local format, max, min = string.format, math.max, math.min

local fillButton
local state = { ready = 0, outside = 0 } -- what the last paint found, for the button and tooltips

local function source()
    return _G.MediEvilTalentBuilds
end

-- Builds ------------------------------------------------------------------------------------------

local function classBuilds()
    local data = source()
    return data and data.classes and data.classes[ns.PlayerClass()] or {}
end

local function buildId(build)
    return build.spec .. ":" .. build.use
end

local USE_NAMES = { questing = L["Questing"], dungeons = L["Dungeons"], both = L["Questing and Dungeons"] }

local function buildName(build)
    if build.use == "both" or not build.use then return build.spec end
    return build.spec .. ", " .. (USE_NAMES[build.use] or build.use)
end

-- "1a25" = tree 1, tier 1, column 2, 5 points. steps: one entry per point, in spending order.
local function unpackOrder(build)
    if build.steps then return build end
    local steps, final = {}, {}
    for tab, tier, column, points in build.order:gmatch("(%d)(%l)(%d)(%d)") do
        tab = tonumber(tab)
        local cell = ns.CellKey(tier:byte() - 96, tonumber(column))
        final[tab] = final[tab] or {}
        for _ = 1, tonumber(points) do
            local rank = (final[tab][cell] or 0) + 1
            final[tab][cell] = rank
            steps[#steps + 1] = { tab = tab, cell = cell, rank = rank }
        end
    end
    build.steps, build.final = steps, final
    return build
end

local function choices(create)
    local char = addon.db and addon.db.char
    if not char then return nil end
    if create and not char.talentAdvice then char.talentAdvice = {} end
    return char.talentAdvice
end

local function chosenBuild(group)
    local saved = choices(false)
    local id = saved and saved[group]
    if not id then return nil end
    for _, build in ipairs(classBuilds()) do
        if buildId(build) == id then return unpackOrder(build) end
    end
    return nil
end

ns.ChosenBuild, ns.BuildName = chosenBuild, buildName

local function petBuild(ctx)
    local data = source()
    local background = select(4, GetTalentTabInfo(1, false, true, ctx.group))
    local kind = type(background) == "string" and background:match("^HunterPet(%a+)$")
    local build = kind and data and data.pets and data.pets[kind]
    return build and unpackOrder(build) or nil
end

local function adviceFor(ctx)
    if not ctx.editable then return nil end
    if ctx.pet then return petBuild(ctx) end
    return chosenBuild(ctx.group)
end

function ns.SetAdvice(build)
    choices(true)[ns.ActiveGroup()] = build and buildId(build) or nil
    if ns.edit then ns.RequestExitEditor() end
    ns.Refresh()
end

-- Progress ----------------------------------------------------------------------------------------

-- cells[tab][cell] = { index, rank }, staged points included
local function readCells(ctx)
    local cells = {}
    for tab = 1, GetNumTalentTabs(false, ctx.pet) or 0 do
        cells[tab] = {}
        for index = 1, GetNumTalents(tab, false, ctx.pet) or 0 do
            local name, _, tier, column, rank, _, _, _, preview = GetTalentInfo(tab, index, false, ctx.pet, ctx.group)
            if name and tier then
                cells[tab][ns.CellKey(tier, column)] = {
                    index = index, rank = ctx.preview and preview or rank or 0,
                }
            end
        end
    end
    return cells
end

-- The points still to take, in order, and how many are spent on talents the build doesn't use. Every earlier point is
-- already there, so each one is allowed as soon as those before it are staged.
local function progress(build, cells)
    local todo, outside = {}, 0
    for _, step in ipairs(build.steps) do
        local talent = cells[step.tab] and cells[step.tab][step.cell]
        if talent and talent.rank < step.rank then
            todo[#todo + 1] = { tab = step.tab, cell = step.cell, index = talent.index }
        end
    end
    for tab, tree in pairs(cells) do
        local final = build.final[tab] or {}
        for cell, talent in pairs(tree) do
            outside = outside + max(0, talent.rank - (final[cell] or 0))
        end
    end
    return todo, outside
end

local function pointsLeft(ctx)
    return max(0, ns.UnspentPoints(ctx) - ns.StagedPoints(ctx))
end

-- Marks the talents on the page: advise = points to put there now, 0 = the next one, once you have a point for it.
function ns.MarkAdvice(ctx, view)
    local build = adviceFor(ctx)
    state.build, state.ready, state.outside = build, 0, 0
    if ctx.editable and not ctx.pet then
        ns.SetDropdownLabel(build and buildName(build) or nil)
    end
    if not build then return end

    local todo, outside = progress(build, readCells(ctx))
    local left = pointsLeft(ctx)
    state.ready, state.outside = min(left, #todo), outside

    local marks = {}
    for k = 1, min(#todo, max(1, left)) do
        local step = todo[k]
        marks[step.tab] = marks[step.tab] or {}
        marks[step.tab][step.index] = (marks[step.tab][step.index] or 0) + (left > 0 and 1 or 0)
    end
    for tab = 1, view.count do
        for _, entry in ipairs(view.trees[tab].talents) do
            entry.advise = marks[tab] and marks[tab][entry.index]
            -- The green pulse says "you may"; with advice on, only the blue glow should draw the eye.
            entry.spendable = false
        end
    end
    state.marks = marks
end

-- Tooltip lines -----------------------------------------------------------------------------------

-- The levels at which the build puts points here, as "10-14, 24". Not for Death Knights: quests give them their points.
local function levelsText(build, tab, cell)
    local runs = {}
    for position, step in ipairs(build.steps) do
        if step.tab == tab and step.cell == cell then
            local level, last = position + 9, runs[#runs]
            if last and last[2] == level - 1 then last[2] = level else runs[#runs + 1] = { level, level } end
        end
    end
    for k, run in ipairs(runs) do
        runs[k] = run[1] == run[2] and tostring(run[1]) or run[1] .. "-" .. run[2]
    end
    return table.concat(runs, ", ")
end

function ns.AdviceTooltip(node, ctx)
    local build = adviceFor(ctx)
    if not build then return end
    local _, _, tier, column, _, maxRank = GetTalentInfo(node.tree, node.index, false, ctx.pet, ctx.group)
    if not tier then return end
    local cell = ns.CellKey(tier, column)
    local want = build.final[node.tree] and build.final[node.tree][cell]
    local tip = GameTooltip
    tip:AddLine(" ")
    tip:AddLine(ctx.pet and L["Talent advice"] or format(L["Talent advice: %s"], buildName(build)), 0.4, 0.75, 1)
    if not want then
        tip:AddLine(L["Not in this build"], 0.5, 0.5, 0.5)
    else
        tip:AddLine(format(L["This build takes rank %d / %d"], want, maxRank or want), 1, 1, 1)
        if not ctx.pet and ns.PlayerClass() ~= "DEATHKNIGHT" then
            tip:AddLine(format(L["Levels: %s"], levelsText(build, node.tree, cell)), 0.8, 0.8, 0.8)
        end
        local now = state.marks and state.marks[node.tree] and state.marks[node.tree][node.index]
        if now and now > 0 then
            tip:AddLine(format(L["Points to put here now: %d"], now), 0.4, 0.75, 1)
        elseif now then
            tip:AddLine(L["Your next point goes here"], 0.4, 0.75, 1)
        end
    end
    tip:Show()
end

-- Filling in the points ---------------------------------------------------------------------------

local function stagedRank(step, ctx)
    local preview = select(9, GetTalentInfo(step.tab, step.index, false, ctx.pet, ctx.group))
    return preview or 0
end

function ns.FillAdvice()
    if InCombatLockdown() then
        ns.Notify(ERR_NOT_IN_COMBAT, "error")
        return
    end
    local ctx = ns.ViewContext()
    local build = adviceFor(ctx)
    if not build or not ctx.preview then return end
    local todo, outside = progress(build, readCells(ctx))
    local count = min(pointsLeft(ctx), #todo)
    if count == 0 then return end

    local key, staged = ns.UndoKey(ctx), 0
    ns.undo[key] = ns.undo[key] or {}
    ns.staging = true -- one repaint at the end instead of one per point
    for k = 1, count do
        local step = todo[k]
        local before = stagedRank(step, ctx)
        AddPreviewTalentPoints(step.tab, step.index, 1, ctx.pet, ctx.group)
        if stagedRank(step, ctx) <= before then break end
        table.insert(ns.undo[key], { tab = step.tab, index = step.index, delta = 1 })
        staged = staged + 1
    end
    ns.staging = nil
    ns.Refresh()

    if staged < count then
        ns.Notify(format(L["Only %d of %d points could be staged — check the trees before applying."], staged, count), "error")
    elseif outside > 0 and not ctx.pet then
        ns.Notify(format(L["Points spent outside this build: %d. A class trainer can reset your talents."], outside))
    else
        ns.Notify(L["Points filled in. Click Apply Changes to learn them."], "ok")
    end
end

local function fillTooltip(button)
    local lines = { button, nil, { L["Fill in my points"], 1, 1, 1 },
        { L["Previews the talents this build takes next, as many as you have points for. Nothing is learned until you click Apply Changes."],
            0.8, 0.8, 0.8, true } }
    if state.outside > 0 then
        lines[#lines + 1] = { format(L["Points spent outside this build: %d. A class trainer can reset your talents."],
            state.outside), 1, 0.5, 0.25, true }
    end
    ns.Tip(unpack(lines, 1, 5))
end

function ns.BuildAdviceButton(footer)
    fillButton = CreateFrame("Button", "DragonUI_TalentFillButton", footer, "UIPanelButtonTemplate")
    fillButton:SetSize(150, 22)
    fillButton:SetText(L["Fill in my points"])
    fillButton:SetPoint("RIGHT", footer, "RIGHT", -128, 0)
    fillButton:SetScript("OnClick", ns.FillAdvice)
    fillButton:SetScript("OnEnter", fillTooltip)
    fillButton:SetScript("OnLeave", GameTooltip_Hide)
    fillButton:Hide()
    if addon.SkinRedButton then addon.SkinRedButton(fillButton) end
end

function ns.UpdateAdviceButton()
    if not fillButton then return end
    local shown = ns.LiveMode() and not ns.edit and state.build ~= nil
    fillButton:SetShownCompat(shown)
    if state.ready > 0 then fillButton:Enable() else fillButton:Disable() end
end

-- The menu ----------------------------------------------------------------------------------------

local function adviceEntries()
    local current = chosenBuild(ns.ActiveGroup())
    local list = {}
    for _, build in ipairs(classBuilds()) do
        list[#list + 1] = {
            text = buildName(build),
            detail = build.use == "both" and USE_NAMES.both or nil,
            checked = build == current,
            func = function() ns.SetAdvice(build) end,
        }
    end
    list[#list + 1] = { isDivider = true }
    list[#list + 1] = { text = L["No advice"], checked = current == nil, func = function() ns.SetAdvice(nil) end }
    return list
end

function ns.AddAdviceMenu(add)
    if #classBuilds() == 0 then return end
    local current = chosenBuild(ns.ActiveGroup())
    add({ text = L["Talent advice"], detail = current and buildName(current) or nil, menu = adviceEntries })
    add({ isDivider = true })
end

-- A line in chat when a level brings a point ------------------------------------------------------

local function announceNext()
    local group = ns.ActiveGroup()
    local build = chosenBuild(group)
    local unspent = GetUnspentTalentPoints(false, false, group) or 0
    if not build or unspent == 0 or ns.win:IsShown() then return end
    local todo = progress(build, readCells({ pet = false, group = group }))
    if not todo[1] then return end
    local link = GetTalentLink(todo[1].tab, todo[1].index, false, false, group)
        or GetTalentInfo(todo[1].tab, todo[1].index, false, false, group)
    DEFAULT_CHAT_FRAME:AddMessage(format(L["Talent advice (%s): next is %s. Unspent points: %d."],
        buildName(build), link, unspent), 0.4, 0.75, 1)
end

-- The point itself arrives a moment after the level-up event.
ns.Listen("PLAYER_LEVEL_UP", function()
    if TM.applied then addon:After(2, announceNext) end
end)
