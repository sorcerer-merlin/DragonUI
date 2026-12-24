-- MediEvil: glyph advice. With a build picked under Talent advice, the glyph page's card lists the six glyphs it wants and
-- where each one stands, and sockets waiting for one get a blue halo. Builds: see build_advice.lua.
-- Hover a glyph in the list for its tooltip; Shift-click puts it in chat or the auction house search.

local addon = select(2, ...)
local TM = addon.TalentModule
local ns = TM.ns
local L = addon.L

local format = string.format

local BLUE = { 0.4, 0.75, 1 }
local STATUS = {
    used = { L["In use"], "ff40e040" },
    bags = { L["In your bags"], "ff66bfff" },
    get = { L["Get this one"], "ff66bfff" },
    full = { L["When a socket opens"], "ff909090" },
    level = { L["At level %d"], "ff909090" },
}

-- What the build wants for this spec -------------------------------------------------------------

-- One entry per glyph, in the build's order: item, spell (once inscribed), minor, status, level, and the socket it can go
-- in. While the build's major glyphs still need levels, its stand-ins fill the empty sockets (standIn = true).
-- others: spells in use that belong to neither.
local function readPlan(group)
    local build = ns.ChosenBuild(group)
    local info = _G.MediEvilTalentBuilds and _G.MediEvilTalentBuilds.glyphInfo
    if not build or not build.glyphs or not info then return nil end

    local wanted = {}
    for _, item in ipairs(build.glyphs) do
        if info[item] then wanted[info[item][1]] = true end
    end
    -- By minor. A glyph the build wants keeps its socket; the rest are free, empty ones first.
    local empty, occupied = { [false] = {}, [true] = {} }, { [false] = {}, [true] = {} }
    local socketOf, spellIn = {}, {}
    for socket = 1, GetNumGlyphSockets() or 0 do
        local enabled, glyphType, spell = GetGlyphSocketInfo(socket, group)
        local minor = glyphType == 2
        if enabled and spell then
            socketOf[spell] = socket
            if not wanted[spell] then
                spellIn[socket] = spell
                table.insert(occupied[minor], socket)
            end
        elseif enabled then
            table.insert(empty[minor], socket)
        end
    end

    local plan = { build = build, others = {}, bySocket = {} }
    local level, waiting = UnitLevel("player"), false
    local function place(entry, socket)
        entry.socket = socket
        entry.status = not socket and "full" or (GetItemCount(entry.item) or 0) > 0 and "bags" or "get"
        if socket then plan.bySocket[socket] = entry end
    end
    for position, item in ipairs(build.glyphs) do
        local spell, needs = unpack(info[item] or {})
        if spell then
            local entry = { item = item, spell = spell, minor = position > 3, level = needs }
            if socketOf[spell] then
                entry.status = "used"
            elseif level < needs then
                entry.status = "level"
                waiting = waiting or not entry.minor
            else
                place(entry, table.remove(empty[entry.minor], 1) or table.remove(occupied[entry.minor], 1))
            end
            plan[#plan + 1] = entry
        end
    end

    if waiting then
        for _, item in ipairs(build.standIns or {}) do
            local spell, needs = unpack(info[item] or {})
            if spell and level >= needs then
                local entry = { item = item, spell = spell, minor = false, level = needs, standIn = true }
                local socket = socketOf[spell]
                if socket and not plan.bySocket[socket] then
                    entry.status = "used"
                    spellIn[socket] = nil
                    plan[#plan + 1] = entry
                elseif not socket and empty[false][1] then
                    place(entry, table.remove(empty[false], 1))
                    plan[#plan + 1] = entry
                end
            end
        end
    end
    for _, spell in pairs(spellIn) do plan.others[#plan.others + 1] = spell end
    return plan
end

-- "Glyph of the Penguin" is cut to "the Penguin".
local function capital(name)
    return (name:gsub("^%l", string.upper))
end

-- The card ----------------------------------------------------------------------------------------

local function statusText(entry)
    local status = STATUS[entry.status]
    local text = format(status[1], entry.level)
    if entry.standIn then text = format(L["%s, for now"], text) end
    return "|c" .. status[2] .. text .. "|r"
end

-- Rows in the card's own format (glyph_page.lua), or nil to leave the card as it was.
function ns.GlyphAdviceRows(group, nameOf, describe)
    local plan = readPlan(group)
    if not plan then return nil end
    local rows = { { kind = "advice", text = format(L["Talent advice: %s"], ns.BuildName(plan.build)) } }
    for _, minor in ipairs({ false, true }) do
        rows[#rows + 1] = { kind = "header", text = minor and MINOR_GLYPH or MAJOR_GLYPH }
        for _, entry in ipairs(plan) do
            if entry.minor == minor then
                rows[#rows + 1] = {
                    kind = "name", icon = GetItemIcon(entry.item), item = entry.item,
                    dim = entry.status == "level" or entry.status == "full",
                    text = capital(nameOf(entry.spell)) .. "   " .. statusText(entry),
                }
                local text = describe(entry.spell)
                if text ~= "" then rows[#rows + 1] = { kind = "desc", text = text } end
            end
        end
    end
    if #plan.others > 0 then
        local names = {}
        for k, spell in ipairs(plan.others) do names[k] = capital(nameOf(spell)) end
        rows[#rows + 1] = { kind = "others", text = format(L["In use, not in this build: %s"], table.concat(names, ", ")) }
    end
    return rows
end

-- A hover and click area over each listed glyph
local hits = {}

local function hitEnter(hit)
    GameTooltip:SetOwner(hit, "ANCHOR_LEFT")
    GameTooltip:SetHyperlink("item:" .. hit.item)
    GameTooltip:Show()
end

local function hitClick(hit)
    local link = select(2, GetItemInfo(hit.item))
    if link then HandleModifiedItemClick(link) end
end

function ns.PlaceGlyphHits(card, spots)
    for index, spot in ipairs(spots) do
        local hit = hits[index]
        if not hit then
            hit = CreateFrame("Button", nil, card)
            hit:SetScript("OnEnter", hitEnter)
            hit:SetScript("OnLeave", GameTooltip_Hide)
            hit:SetScript("OnClick", hitClick)
            hits[index] = hit
        end
        hit.item = spot.item
        hit:ClearAllPoints()
        hit:SetPoint("TOPLEFT", card, "TOPLEFT", spot.x, -spot.top)
        hit:SetSize(spot.width, spot.height)
        hit:Show()
    end
    for index = #spots + 1, #hits do hits[index]:Hide() end
end

-- The sockets -------------------------------------------------------------------------------------

function ns.MarkGlyphSockets(buttons, group)
    local plan = group == ns.ActiveGroup() and readPlan(group) or nil
    for _, button in ipairs(buttons) do
        local entry = plan and button.socket and plan.bySocket[button.socket]
        button.advised = entry
        if entry and not button.adviceHalo then
            local halo = button:CreateTexture(nil, "BORDER")
            -- Empty up to the gold ring's outer edge, so it only shows around the socket.
            halo:SetTexture(addon._dir .. "Talents\\glyph-advice-halo.tga")
            halo:SetBlendMode("ADD")
            halo:SetVertexColor(0.12, 0.58, 1)
            halo:SetPoint("CENTER", button, "CENTER", 0, 0)
            button.adviceHalo = halo
        end
        if button.adviceHalo then
            if entry then
                button.adviceHalo:SetSize(button.ringSize * 2, button.ringSize * 2)
                button.adviceHalo:Show()
            else
                button.adviceHalo:Hide()
            end
        end
    end
end

function ns.GlyphAdviceTooltip(button, nameOf)
    local entry = button.advised
    if not entry then return end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(format(L["Talent advice: %s"], capital(nameOf(entry.spell))), BLUE[1], BLUE[2], BLUE[3])
    if entry.status == "bags" then
        GameTooltip:AddLine(L["It's in your bags: right-click it there, then click this socket."], 0.8, 0.8, 0.8, true)
    end
    GameTooltip:Show()
end

-- Glyphs coming into or leaving the bags change the list.
local waiting
ns.Listen("BAG_UPDATE", function()
    if waiting or not TM.applied or not ns.GlyphView() or not ns.win:IsShown() then return end
    waiting = true
    addon:After(0.2, function()
        waiting = nil
        TM.GlyphsRefresh()
    end)
end)
