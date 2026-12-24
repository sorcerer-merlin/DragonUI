-- MediEvil: the How to Play tab. The specs on the left (after Legion's Specialization tab), and beside them the spells each
-- one uses, in order, with a line on when (after the Core Abilities page in Mists' spellbook). Text: guide_data.lua.
-- It opens on the build picked under Talent advice; looking at another spec changes nothing on the character.

local addon = select(2, ...)
local TM = addon.TalentModule
local ns = TM.ns
local L = addon.L

local floor, format, max, min = math.floor, string.format, math.max, math.min

local USES = { "questing", "dungeons" }
local SIDE_X, SIDE_W = 34, 226
local CARD_X, CARD_W, CARD_TOP = { 276, 694 }, 408, 62
local BLUE, GOLD, GREY = { 0.4, 0.75, 1 }, { 1, 0.82, 0 }, { 0.5, 0.5, 0.5 }

local root, about, note, switch, choose
local specButtons, specRows, cards = {}, {}, {}
local view = { spec = 1, use = "questing" }

function ns.GuideView()
    return ns.GlyphView() and ns.guidePage or false
end

function ns.HasGuide()
    return ns.GUIDES[ns.PlayerClass()] ~= nil
end

-- What the character knows ------------------------------------------------------------------------

-- By name, the client only finds spells in the spellbook, and it finds the best rank.
local function knownSpell(spell)
    local name = GetSpellInfo(spell)
    return name and GetSpellInfo(name) ~= nil, name
end

local function knownTalents()
    local known, group = {}, ns.ActiveGroup()
    for tab = 1, GetNumTalentTabs(false, false) or 0 do
        for index = 1, GetNumTalents(tab, false, false) or 0 do
            local name, _, _, _, rank = GetTalentInfo(tab, index, false, false, group)
            if name and rank and rank > 0 then known[name] = true end
        end
    end
    return known
end

local function bestOf(chain)
    local best = chain[1]
    for _, spell in ipairs(chain) do
        if knownSpell(spell) then best = spell end
    end
    return best
end

local function rowLevel(row, spell)
    return row.level or ns.GUIDE_LEVELS[spell]
end

-- One list of lines per card: headers, and rows with their spell and whether it can be used yet.
local function readCard(sections, talents)
    local lines = {}
    for _, section in ipairs(sections) do
        local header = { header = section.title }
        lines[#lines + 1] = header
        for _, row in ipairs(section) do
            local replaced = row.untilKnown and knownSpell(row.untilKnown)
            local skipped = row.onlyKnown and not knownSpell(row.spell)
            if not replaced and not skipped then
                local spell = row.chain and bestOf(row.chain) or row.spell
                local known, name = knownSpell(spell)
                local talent = row.talent and GetSpellInfo(row.talent)
                if name then
                    lines[#lines + 1] = {
                        spell = spell, name = name, text = row.text, level = rowLevel(row, spell), talent = talent,
                        fromTalent = row.level ~= nil, known = known and (not talent or talents[talent]) and true or false,
                    }
                end
            end
        end
        if lines[#lines] == header then lines[#lines] = nil end
    end
    return lines
end

-- Rows --------------------------------------------------------------------------------------------

local function bestLink(row)
    return row.known and GetSpellLink(row.name) or GetSpellLink(row.spell)
end

local function rowEnter(self)
    local link = self.row and bestLink(self.row)
    if not link then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink(link)
    GameTooltip:Show()
end

local function rowClick(self)
    if IsModifiedClick("CHATLINK") and ChatEdit_GetActiveWindow() then
        local link = bestLink(self.row)
        if link then ChatEdit_InsertLink(link) end
    end
end

local function newRow(card)
    local row = CreateFrame("Button", nil, card)
    row:SetWidth(CARD_W - 44)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(28, 28)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)
    row.name = row:CreateFontString(nil, "OVERLAY", "SystemFont_Shadow_Med1")
    row.name:SetJustifyH("LEFT")
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", 42, 0)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.text:SetJustifyH("LEFT")
    row.text:SetWidth(CARD_W - 44 - 46)
    row.text:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
    row:SetScript("OnEnter", rowEnter)
    row:SetScript("OnLeave", GameTooltip_Hide)
    row:SetScript("OnClick", rowClick)
    return row
end

local function statusText(line)
    if line.known then return "" end
    local text
    if line.fromTalent and line.level and UnitLevel("player") >= line.level then
        text = L["Needs a talent"]
    elseif line.level then
        text = format(L["At level %d"], line.level)
    else
        text = L["Not learned yet"]
    end
    return "   |cff808080" .. text .. "|r"
end

local function fillRow(row, line)
    row.row = line
    row.icon:SetTexture((select(3, GetSpellInfo(line.spell))))
    row.icon:SetDesaturated(not line.known)
    row.icon:SetAlpha(line.known and 1 or 0.6)
    row.name:SetText(line.name .. statusText(line))
    local rgb = line.known and GOLD or GREY
    row.name:SetTextColor(rgb[1], rgb[2], rgb[3])
    row.text:SetText(line.text)
    local shade = line.known and 0.85 or 0.5
    row.text:SetTextColor(shade, shade, shade)
    return max(28, row.name:GetStringHeight() + 3 + row.text:GetStringHeight())
end

-- Cards -------------------------------------------------------------------------------------------

local function newCard(index)
    local card = CreateFrame("Frame", nil, root)
    card:SetPoint("TOPLEFT", root, "TOPLEFT", CARD_X[index], -CARD_TOP)
    card:SetWidth(CARD_W)
    card.rows, card.headers = {}, {}
    local file = addon._dir .. "Talents\\glyph-effects-card"
    -- The glyph page's card art: top, a stretched middle, bottom.
    for key, v in pairs({ head = { 0, 0.390625 }, body = { 0.4375, 0.46875 }, foot = { 0.515625, 0.90234375 } }) do
        local slice = card:CreateTexture(nil, "BACKGROUND")
        slice:SetTexture(file)
        slice:SetTexCoord(0, 0.859375, v[1], v[2])
        card[key] = slice
    end
    card.head:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
    card.head:SetSize(CARD_W, 100)
    card.foot:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
    card.foot:SetSize(CARD_W, 99)
    card.body:SetPoint("TOPLEFT", card.head, "BOTTOMLEFT", 0, 0)
    card.body:SetPoint("BOTTOMRIGHT", card.foot, "TOPRIGHT", 0, 0)
    return card
end

local PAD = 26

local function paintCard(card, lines, height)
    card:SetHeight(height)
    local rowCount, headerCount, total, gaps = 0, 0, 0, 0
    for index, line in ipairs(lines) do
        if line.header then
            headerCount = headerCount + 1
            local header = card.headers[headerCount]
            if not header then
                header = card:CreateFontString(nil, "OVERLAY", "SystemFont_Shadow_Large")
                header:SetTextColor(1, 0.8, 0.333)
                card.headers[headerCount] = header
            end
            header:SetText(line.header)
            line.widget, line.height, line.gap = header, header:GetStringHeight(), index > 1 and 20 or 0
        else
            rowCount = rowCount + 1
            local row = card.rows[rowCount] or newRow(card)
            card.rows[rowCount] = row
            line.height, line.gap = fillRow(row, line), 10
            row:SetHeight(line.height)
            line.widget = row
        end
        total, gaps = total + line.height, gaps + line.gap
    end
    -- A long list closes up its gaps instead of running out of the card.
    local squeeze = gaps > 0 and min(1, max(0.2, (height - 2 * PAD - total) / gaps)) or 1
    local y = PAD
    for _, line in ipairs(lines) do
        y = y + line.gap * squeeze
        line.widget:ClearAllPoints()
        line.widget:SetPoint("TOPLEFT", card, "TOPLEFT", 24, -floor(y))
        line.widget:Show()
        y = y + line.height
    end
    for index = rowCount + 1, #card.rows do card.rows[index]:Hide() end
    for index = headerCount + 1, #card.headers do card.headers[index]:Hide() end
    return y + PAD
end

-- Specs -------------------------------------------------------------------------------------------

local function newSpecButton(index)
    local button = CreateFrame("Button", nil, root)
    button:SetSize(SIDE_W, 62)
    button:SetPoint("TOPLEFT", root, "TOPLEFT", SIDE_X, -(CARD_TOP + 14 + (index - 1) * 70))
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetSize(44, 44)
    button.icon:SetPoint("CENTER", button, "LEFT", 32, 0)
    button.ring = button:CreateTexture(nil, "OVERLAY")
    button.ring:SetSize(78, 78)
    button.ring:SetPoint("CENTER", button.icon, "CENTER", 0, 0)
    button.name = button:CreateFontString(nil, "OVERLAY", "SystemFont_Shadow_Large")
    button.name:SetPoint("BOTTOMLEFT", button, "LEFT", 68, 0)
    button.mine = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    button.mine:SetPoint("TOPLEFT", button, "LEFT", 68, -3)
    button.mine:SetTextColor(BLUE[1], BLUE[2], BLUE[3])
    button:SetScript("OnClick", function()
        if view.spec == index then return end
        PlaySound("igCharacterInfoTab")
        view.spec = index
        ns.PaintGuide()
    end)
    button:SetScript("OnEnter", function(self) self.hovered = true ns.PaintGuideSpecs() end)
    button:SetScript("OnLeave", function(self) self.hovered = false ns.PaintGuideSpecs() end)
    return button
end

-- The tree with the most points, 0 without any.
local function ownSpec()
    local best, most = 0, 0
    for tab = 1, GetNumTalentTabs(false, false) or 0 do
        local _, _, points = GetTalentTabInfo(tab, false, false, ns.ActiveGroup())
        if (points or 0) > most then best, most = tab, points end
    end
    return best
end

function ns.PaintGuideSpecs()
    local mine = ownSpec()
    for index, button in ipairs(specButtons) do
        local name, icon = GetTalentTabInfo(index, false, false, ns.ActiveGroup())
        local chosen = index == view.spec
        SetPortraitToTexture(button.icon, icon)
        button.icon:SetDesaturated(not chosen)
        button.ring:SetTexture(addon._dir .. (chosen and "Talents\\glyph-ring-gold" or "Talents\\glyph-ring-desat"))
        button.name:SetText(name)
        local shade = (chosen and 1) or (button.hovered and 0.85) or 0.55
        button.icon:SetAlpha(chosen and 1 or shade)
        button.name:SetTextColor(shade, chosen and 0.82 or shade, chosen and 0 or shade)
        button.mine:SetText(index == mine and L["Your specialization"] or "")
    end
end

-- Questing or Dungeons, in the footer -------------------------------------------------------------

local function paintSwitch()
    for _, use in ipairs(USES) do
        local button = switch.buttons[use]
        local shade = (use == view.use and 1) or (button.hovered and 0.8) or 0.5
        button.text:SetTextColor(shade, shade, shade)
        button.underline:SetShownCompat(use == view.use)
    end
end

local function buildSwitch()
    switch = CreateFrame("Frame", nil, ns.footer)
    switch:SetFrameLevel(ns.footer:GetFrameLevel() + 2)
    switch:SetHeight(26)
    switch:SetPoint("CENTER", ns.footer, "CENTER", 0, 0)
    switch.buttons = {}
    local x = 0
    for _, use in ipairs(USES) do
        local button = CreateFrame("Button", nil, switch)
        button.text = button:CreateFontString(nil, "OVERLAY", "SystemFont_Shadow_Large")
        button.text:SetPoint("CENTER", button, "CENTER", 0, 0)
        button.text:SetText((use == "questing" and L["Questing"] or L["Dungeons"]):upper())
        local width = button.text:GetStringWidth() + 8
        button:SetSize(width, 26)
        button:SetPoint("LEFT", switch, "LEFT", x, 0)
        x = x + width + 40
        local line = button:CreateTexture(nil, "OVERLAY")
        line:SetTexture(1, 0.82, 0, 0.9)
        line:SetHeight(2)
        line:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 2, 0)
        line:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 0)
        button.underline = line
        button:SetScript("OnClick", function()
            if view.use == use then return end
            PlaySound("igCharacterInfoTab")
            view.use = use
            ns.PaintGuide()
        end)
        button:SetScript("OnEnter", function(self) self.hovered = true paintSwitch() end)
        button:SetScript("OnLeave", function(self) self.hovered = false paintSwitch() end)
        switch.buttons[use] = button
    end
    switch:SetWidth(x - 40)
    switch:Hide()
end

function ns.UpdateGuideSwitch()
    if switch then switch:SetShownCompat(ns.GuideView() and ns.TalentsUnlocked()) end
end

-- Below level 10 there is no spec yet: the left column says what the choice will be.
local function newSpecRow()
    local row = CreateFrame("Frame", nil, root)
    row:SetWidth(SIDE_W)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(30, 30)
    row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -4)
    row.ring = row:CreateTexture(nil, "OVERLAY")
    row.ring:SetSize(53, 53)
    row.ring:SetPoint("CENTER", row.icon, "CENTER", 0, 0)
    row.ring:SetTexture(addon._dir .. "Talents\\glyph-ring-gold")
    row.name = row:CreateFontString(nil, "OVERLAY", "SystemFont_Shadow_Med1")
    row.name:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", 48, 0)
    row.about = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.about:SetTextColor(0.75, 0.75, 0.75)
    row.about:SetWidth(SIDE_W - 48)
    row.about:SetJustifyH("LEFT")
    row.about:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -3)
    return row
end

local function paintSide(guides, early)
    about:ClearAllPoints()
    about:SetPoint("TOPLEFT", root, "TOPLEFT", SIDE_X, -(CARD_TOP + (early and 14 or 26 + #guides * 70)))
    choose:SetShownCompat(early)
    for index, button in ipairs(specButtons) do
        button:SetShownCompat(not early)
        local row = specRows[index] or newSpecRow()
        specRows[index] = row
        row:SetShownCompat(early)
        if early then
            local name, icon = GetTalentTabInfo(index, false, false, ns.ActiveGroup())
            SetPortraitToTexture(row.icon, icon)
            row.name:SetText(name)
            row.about:SetText(guides[index].about)
            row:SetHeight(max(40, row.name:GetStringHeight() + 3 + row.about:GetStringHeight()))
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", index == 1 and choose or specRows[index - 1], "BOTTOMLEFT", 0, index == 1 and -12 or -14)
        end
    end
end

-- The page ----------------------------------------------------------------------------------------

local function buildRoot()
    local win = ns.win
    root = CreateFrame("Frame", "DragonUI_TalentGuideRoot", win)
    root:SetFrameLevel(win:GetFrameLevel() + 3)
    root:SetPoint("TOPLEFT", win, "TOPLEFT", 0, -ns.ART_TOP)
    root:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", 0, ns.FOOTER_H)
    root:Hide()

    local heading = root:CreateFontString(nil, "OVERLAY", "SystemFont_Shadow_Huge1")
    heading:SetTextColor(1, 1, 1)
    heading:SetPoint("TOP", root, "TOP", 0, -24)
    heading:SetText(L["How to Play"]:upper())

    local count = #ns.GUIDES[ns.PlayerClass()]
    for index = 1, count do specButtons[index] = newSpecButton(index) end

    about = root:CreateFontString(nil, "OVERLAY", "SystemFont_Shadow_Med1")
    about:SetTextColor(1, 1, 1)
    about:SetPoint("TOPLEFT", root, "TOPLEFT", SIDE_X, -(CARD_TOP + 26 + count * 70))
    note = root:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetTextColor(0.75, 0.75, 0.75)
    note:SetPoint("TOPLEFT", about, "BOTTOMLEFT", 0, -14)
    note:SetSpacing(2)
    for _, text in ipairs({ about, note }) do
        text:SetWidth(SIDE_W)
        text:SetJustifyH("LEFT")
    end

    choose = root:CreateFontString(nil, "OVERLAY", "SystemFont_Shadow_Med1")
    choose:SetTextColor(BLUE[1], BLUE[2], BLUE[3])
    choose:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, -28)
    choose:SetText(L["At level 10 you choose one of these:"])

    for index = 1, 2 do cards[index] = newCard(index) end
    buildSwitch()
end

function ns.PaintGuide()
    local guides = ns.GUIDES[ns.PlayerClass()]
    if not guides then return end
    if not root then buildRoot() end
    -- The talent trees' own background, for the spec on show.
    ns.glyphArt:Hide()
    local early = not ns.TalentsUnlocked()
    ns.SetClassArt(ns.PlayerClass(), early and 1 or view.spec, false)
    ns.fx:Show()
    ns.SetPortraitClass(ns.PlayerClass())
    ns.SetTitle(L["How to Play"])
    ns.HideTrees()
    root:Show()

    local guide = early and guides.firstSteps or guides[view.spec] or guides[1]
    local page = early and guide or guide[view.use]
    paintSide(guides, early)
    if not early then ns.PaintGuideSpecs() end
    ns.UpdateGuideSwitch()
    about:SetText(guide.about)
    note:SetText(page.note)

    local talents, height = knownTalents(), root:GetHeight() - CARD_TOP - 12
    for index = 1, 2 do paintCard(cards[index], readCard(page[index], talents), height) end
    paintSwitch()
end

local function startView()
    local build = ns.Call("ChosenBuild", ns.ActiveGroup())
    view.spec, view.use = 0, "questing"
    if build then
        for tab = 1, GetNumTalentTabs(false, false) or 0 do
            if GetTalentTabInfo(tab, false, false, ns.ActiveGroup()) == build.spec then view.spec = tab end
        end
        if build.use == "dungeons" then view.use = "dungeons" end
    end
    if view.spec == 0 then view.spec = max(1, ownSpec()) end
end

function ns.HideGuideRoot()
    if root then root:Hide() end
end

-- Stands in for the glyph page, so everything that belongs to the talent trees stays away here too.
function ns.OpenGuidePage()
    startView()
    ns.wantPet = false
    ns.SetGlyphPage(true)
    ns.Call("HideGlyphRoot")
    ns.guidePage = true
end

-- A new spell lights up its row.
local waiting
ns.Listen("SPELLS_CHANGED", function()
    if waiting or not TM.applied or not ns.GuideView() or not ns.win:IsShown() then return end
    waiting = true
    addon:After(0.2, function()
        waiting = nil
        if ns.GuideView() and ns.win:IsShown() then ns.PaintGuide() end
    end)
end)

-- Patch-Y's new player tutorial (FrameXML/NewPlayerTutorial.lua) ends by pointing at this page, if the class has one.
function DragonUI_HasHowToPlay()
    return TM.applied and ns.HasGuide() or false
end
