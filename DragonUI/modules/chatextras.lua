-- MediEvil Ages additions to DragonUI chat (kept out of chatmods.lua, which is upstream NeticSoul code).
-- Chat copy mode: instead of a separate copy window, the chat window itself turns selectable. A text box with the
-- whole scrollback is laid exactly over the chat window; drag to select, Ctrl+C or the buttons copy, Esc leaves.
-- Needs the MediEvil client (CopyToClipboard, GetClipboardCopyCount, EditBox:CopyHighlight); on any other client
-- chatmods keeps its old copy window.

local addon = select(2, ...)

local _G = _G
local format, gsub = string.format, string.gsub
local tinsert, table_concat = table.insert, table.concat
local floor = math.floor
local pairs, select = pairs, select

local NATIVE = type(_G.CopyToClipboard) == "function" and type(_G.GetClipboardCopyCount) == "function"

-- Tracker window colours (objectivetracker.lua) so copy mode reads as "our" UI; the bright border marks the mode.
local BG_R, BG_G, BG_B, BG_A = 0.02, 0.05, 0.12, 0.94
local BORDER_R, BORDER_G, BORDER_B = 0.35, 0.55, 0.9
local LIVE_BATCH_DELAY = 0.25 -- seconds; new chat lines are folded in at most this often
local NOTE_TIME = 2.5         -- seconds the "Copied" note stays

-- rawget: DragonUI's AceLocale table reports "Missing entry" for any key it lacks, and these strings are ours.
local L = addon.L or {}
local function T(key) return rawget(L, key) or key end

local CopyMode = {
    frame = nil,      -- overlay
    chatFrame = nil,  -- ChatFrameN being copied from
    pending = 0,      -- new messages not shown yet
    dirty = false,    -- user clicked/selected since the last refresh
    hooked = {},
}
addon.ChatCopyModeState = CopyMode

local RestoreChatText -- defined with Open/Close below; the overlay's OnHide calls it

-- ============================================================================
-- TEXT
-- ============================================================================

local typeColors
local function ColorForType(typeID)
    if not typeColors then
        typeColors = {}
        for _, info in pairs(ChatTypeInfo) do
            if info.id then
                typeColors[info.id] = format("|cff%02x%02x%02x", floor((info.r or 1) * 255), floor((info.g or 1) * 255), floor((info.b or 1) * 255))
            end
        end
    end
    return typeColors[typeID]
end

local function BuildText(chatFrame)
    local lines = {}
    local count = chatFrame:GetNumMessages() or 0
    for i = 1, count do
        local text, _, typeID = chatFrame:GetMessageInfo(i)
        if text then
            local color = typeID and ColorForType(typeID)
            lines[#lines + 1] = color and (color .. text .. "|r") or text
        end
    end
    return table_concat(lines, "\n"), count
end

-- ============================================================================
-- OVERLAY
-- ============================================================================

local function ShowNote(text)
    local f = CopyMode.frame
    f.note:SetText(text)
    f.note:SetAlpha(1)
    f.noteTime = NOTE_TIME
end

-- A multi-line edit box sizes its height from its text, but only lays the text out while it has a valid rect, and a
-- scroll child's rect is its TOPLEFT point plus its own size. Once the height hits 0 it has no rect, never lays the
-- text out again and stays at 0 (text there, nothing drawn; also why the middle selection highlight never anchored).
-- A starting height breaks that loop; the client then sets the real height from the text.
local function KickHeight(edit)
    if edit:GetHeight() < 1 then
        edit:SetHeight(20)
    end
end

-- Every scroll goes through here so the thin position bar moves with the view.
local function SetScroll(pos)
    local sc = CopyMode.frame.scroll
    local range = sc:GetVerticalScrollRange()
    pos = math.max(0, math.min(range, pos))
    sc:SetVerticalScroll(pos)
    if CopyMode.frame.UpdateThinBar then CopyMode.frame.UpdateThinBar() end
end

local function AtBottom()
    local scroll = CopyMode.frame.scroll
    return scroll:GetVerticalScroll() >= scroll:GetVerticalScrollRange() - 2
end

-- The cursor sits at the very end after every refresh; anywhere else means the user clicked, dragged or used the
-- keys, so live lines must not replace the text under them.
local function UserIsBusy()
    local f = CopyMode.frame
    return f.edit:GetCursorPosition() < #(f.fullText or "")
end

local function ScrollToBottom()
    local f = CopyMode.frame
    f.edit:SetCursorPosition(#(f.fullText or ""))
    f.scroll:UpdateScrollChildRect()
    SetScroll(f.scroll:GetVerticalScrollRange())
    -- The box only grows to the new text's height on the next layout, so do it again a couple of frames later.
    f.bottomFrames = 2
end

local function UpdateNewBar()
    local f = CopyMode.frame
    if CopyMode.pending > 0 then
        f.newBar.text:SetText(format(T("%d new messages - click to show"), CopyMode.pending))
        f.newBar:Show()
    else
        f.newBar:Hide()
    end
end

local function Refresh(keepScroll)
    local f, cf = CopyMode.frame, CopyMode.chatFrame
    if not (f and cf) then return end
    local text = BuildText(cf)
    f.fullText = text
    local wasBottom = not keepScroll or AtBottom()
    local scrollPos = f.scroll:GetVerticalScroll()
    KickHeight(f.edit)
    f.edit:SetText(text)
    CopyMode.pending = 0
    CopyMode.dirty = false
    UpdateNewBar()
    if wasBottom then
        ScrollToBottom()
    else
        f.scroll:UpdateScrollChildRect()
        SetScroll(scrollPos)
    end
end

local function Layout()
    local f, cf = CopyMode.frame, CopyMode.chatFrame
    f:ClearAllPoints()
    -- Text sits exactly where the chat text does, at the chat's width (so lines wrap the same).
    -- Edges match the Tracker Window panel (6 past the sides, 5 below); the top stays under its title bar. The thin
    -- position bar sits in the right-hand padding like the chat's, so no extra width.
    f:SetPoint("TOPLEFT", cf, "TOPLEFT", -6, 0)
    f:SetPoint("BOTTOMRIGHT", cf, "BOTTOMRIGHT", 6, -5)
    -- Font goes on our OWN font object: in this client EditBox:SetFont/SetSpacing/SetIndentedWordWrap change the box's
    -- font object, and with the shared ChatFontNormal that rewrote chat's font too (14 became 13) and broke the
    -- selection highlight. No indent or spacing calls at all (the box would indent every line, not per message).
    local font, size, flags = cf:GetFont()
    if font then
        f.font:SetFont(font, floor(size + 0.5), flags or "")
        f.edit:SetFontObject(f.font)
    end
    f.edit:SetWidth(math.max(50, cf:GetWidth()))
end

local function CreateOverlay()
    local f = CreateFrame("Frame", "DragonUI_ChatCopyMode", UIParent)
    f:SetFrameStrata("DIALOG")
    f:EnableMouse(true) -- nothing under copy mode gets clicks (no stray mouselook or world clicks)
    f:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    f:SetBackdropColor(BG_R, BG_G, BG_B, BG_A)
    f:SetBackdropBorderColor(BORDER_R, BORDER_G, BORDER_B, 1)
    f:Hide()

    -- Header along the top inside the window (the chat tabs above stay clickable): hint left, buttons right.
    local header = CreateFrame("Frame", nil, f)
    header:SetHeight(22)
    header:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    header:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
    header:EnableMouse(true)
    header:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    header:SetBackdropColor(0.06, 0.12, 0.28, 0.97)
    header:SetBackdropBorderColor(BORDER_R, BORDER_G, BORDER_B, 1)
    f.header = header

    local close = CreateFrame("Button", nil, header, "UIPanelCloseButton")
    close:SetWidth(22)
    close:SetHeight(22)
    close:SetPoint("RIGHT", header, "RIGHT", 1, 0)
    close:SetScript("OnClick", function() CopyMode.Close() end)

    local function MakeButton(label, onClick)
        local b = CreateFrame("Button", nil, header, "UIPanelButtonTemplate")
        b:SetHeight(16)
        b:SetText(label)
        b:SetWidth(b:GetFontString():GetStringWidth() + 16)
        b:SetScript("OnClick", onClick)
        return b
    end

    local copyAll = MakeButton(T("Copy All"), function()
        local n = CopyToClipboard(f.fullText or "")
        local lines = select(2, gsub(f.fullText or "", "\n", "\n")) + ((f.fullText or "") ~= "" and 1 or 0)
        f.lastCount = GetClipboardCopyCount()
        ShowNote(n and n > 0 and format(T("Copied all %d lines"), lines) or T("Nothing to copy"))
    end)
    copyAll:SetPoint("RIGHT", close, "LEFT", -2, 0)

    local copySel = MakeButton(T("Copy Selection"), function()
        local n = f.edit:CopyHighlight()
        f.lastCount = GetClipboardCopyCount()
        ShowNote(n and T("Copied the selection") or T("Select some text first (drag over it)"))
        f.edit:SetFocus()
    end)
    copySel:SetPoint("RIGHT", copyAll, "LEFT", -4, 0)

    local hint = header:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("LEFT", header, "LEFT", 8, 0)
    hint:SetPoint("RIGHT", copySel, "LEFT", -6, 0)
    hint:SetJustifyH("LEFT")
    hint:SetText(T("Copy mode")) -- the how-to is in the header's tooltip; there's no room for it here
    f.hint = hint

    -- The full how-to on hover; the header itself is too narrow for it.
    header:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine(T("Copy mode"), 1, 1, 1)
        GameTooltip:AddLine(T("Drag over text, or Shift+arrows / Shift+Ctrl+Home/End, to select."), nil, nil, nil, 1)
        GameTooltip:AddLine(T("Ctrl+C or Copy Selection copies it; Copy All copies everything."), nil, nil, nil, 1)
        GameTooltip:AddLine(T("Mouse wheel scrolls (Ctrl faster, Shift to the end)."), nil, nil, nil, 1)
        GameTooltip:AddLine(T("Enter goes back to typing chat; Esc, the X or double-clicking the tab leaves."), nil, nil, nil, 1)
        GameTooltip:Show()
    end)
    header:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- The note sits over the hint so it's where the eyes already are.
    local note = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    note:SetPoint("LEFT", header, "LEFT", 8, 0)
    note:SetPoint("RIGHT", copySel, "LEFT", -6, 0)
    note:SetJustifyH("LEFT")
    note:SetTextColor(0.4, 1, 0.4)
    note:SetAlpha(0)
    f.note = note

    local scroll = CreateFrame("ScrollFrame", "DragonUI_ChatCopyModeScroll", f, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 6, -2) -- overlay starts 6 left of the chat, so text lines up
    scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 6)
    f.scroll = scroll

    -- Thin position bar like the chat window's instead of Blizzard's arrows-and-thumb bar (wheel, keys and drag-select
    -- scroll). The template's bar is parked on a hidden frame: SetScroll still feeds it values, nobody sees or clicks it.
    local blizzBar = _G["DragonUI_ChatCopyModeScrollScrollBar"]
    if blizzBar then
        -- Its OnValueChanged calls GetParent():SetVerticalScroll, which the parking frame lacks; the template's
        -- range/scroll handlers still set values on it, so the script goes too.
        blizzBar:SetScript("OnValueChanged", nil)
        local parking = CreateFrame("Frame")
        parking:Hide()
        blizzBar:SetParent(parking)
    end
    local thin = f:CreateTexture(nil, "OVERLAY")
    thin:SetTexture(1, 1, 1, 1)
    thin:SetVertexColor(BORDER_R, BORDER_G, BORDER_B, 0.9)
    thin:SetWidth(3)
    thin:Hide()
    function f.UpdateThinBar()
        local range, viewH = scroll:GetVerticalScrollRange() or 0, scroll:GetHeight() or 0
        if range < 1 or viewH <= 0 then thin:Hide() return end
        local h = math.max(8, viewH * viewH / (viewH + range))
        local frac = math.min(1, math.max(0, scroll:GetVerticalScroll() / range))
        thin:ClearAllPoints()
        thin:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 1, -(viewH - h) * frac)
        thin:SetHeight(h)
        thin:Show()
    end
    scroll:HookScript("OnScrollRangeChanged", function() f.UpdateThinBar() end)
    scroll:HookScript("OnSizeChanged", function() f.UpdateThinBar() end)

    local edit = CreateFrame("EditBox", "DragonUI_ChatCopyModeBox", scroll)
    edit:SetMultiLine(true)
    edit:SetMaxLetters(0)
    edit:SetMaxBytes(0)
    edit:SetAutoFocus(false)
    edit:EnableMouse(true)
    -- Private font object (never touch the shared ChatFontNormal). It INHERITS from GameFontHighlight rather than
    -- CopyFontObject(ChatFontNormal): the copy only takes a font's own settings, and without Chatter ChatFontNormal
    -- inherits most of its, so the copy came out incomplete and drew nothing. Layout puts chat's face and size on top.
    f.font = CreateFont("DragonUI_ChatCopyModeFont")
    f.font:SetFontObject(GameFontHighlight)
    f.font:SetTextColor(1, 1, 1, 1)
    f.font:SetShadowColor(0, 0, 0, 1)
    f.font:SetShadowOffset(1, -1)
    edit:SetFontObject(f.font)
    edit:SetWidth(300)
    edit:SetHeight(50)
    scroll:SetScrollChild(edit)
    f.edit = edit

    -- Selection follows the cursor (Shift+arrows, Shift+Ctrl+Home/End, dragging past the edge). The client sends
    -- OnCursorChanged after the box's own OnUpdate each frame, and Blizzard's ScrollingEdit_OnUpdate never moved the
    -- view here, so the overlay's OnUpdate (FollowCursor) does it instead.
    edit:SetScript("OnCursorChanged", function(self, x, y, w, h)
        -- y is measured from the text, which starts below the top inset (the blank line, see Layout)
        local _, _, top = self:GetTextInsets()
        f.cursorY = -y + (top or 0)
        f.cursorH = h
        f.followCursor = true
    end)
    -- Read-only: typing puts the text back. Selection and cursor keys still work.
    edit:SetScript("OnTextChanged", function(self, userInput)
        if userInput then
            local pos = self:GetCursorPosition()
            self:SetText(f.fullText or "")
            self:SetCursorPosition(pos)
        end
    end)
    edit:SetScript("OnEscapePressed", function() CopyMode.Close() end)
    -- Enter leaves copy mode and opens the chat box, so typing a message or /command works like normal.
    edit:SetScript("OnEnterPressed", function()
        CopyMode.Close()
        ChatFrame_OpenChat("")
    end)
    -- No OnMouseDown script on the box: CSimpleEditBox skips its own click/drag selection when a script handles the
    -- click. "Has the user moved off the end" (see UserIsBusy) is the selection test instead.

    -- Clicking empty space below the text still focuses the box.
    scroll:EnableMouse(true)
    scroll:SetScript("OnMouseDown", function() edit:SetFocus() end)

    -- Mouse wheel matches chat: 1 line a notch, Ctrl = 3 lines, Shift = to top/bottom. The box on top caught the wheel
    -- before the scroll frame template's handler saw it, so the box, scroll frame and overlay all share this one.
    local function OnWheel(_, delta)
        local _, lineH = edit:GetFont()
        local step = (lineH or 12) * (IsControlKeyDown() and 3 or 1)
        local range, pos = scroll:GetVerticalScrollRange(), scroll:GetVerticalScroll()
        local target = IsShiftKeyDown() and (delta > 0 and 0 or range) or (pos - delta * step)
        SetScroll(target)
    end
    for _, w in pairs({ scroll, f }) do -- the box passes the wheel through to these, so it needs none of its own
        w:EnableMouseWheel(true)
        w:SetScript("OnMouseWheel", OnWheel)
    end

    -- "N new messages" bar along the bottom; click to fold them in.
    local newBar = CreateFrame("Button", nil, f)
    newBar:SetHeight(18)
    newBar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 4, 6)
    newBar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -26, 6)
    newBar:SetFrameLevel(scroll:GetFrameLevel() + 5)
    local nbg = newBar:CreateTexture(nil, "BACKGROUND")
    nbg:SetAllPoints()
    nbg:SetTexture(0.1, 0.25, 0.55, 0.9)
    newBar.text = newBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    newBar.text:SetPoint("CENTER")
    newBar:SetScript("OnClick", function() Refresh(false) end)
    newBar:Hide()
    f.newBar = newBar

    -- Ctrl+C confirmation and live-line batching, only while copy mode is open.
    f:SetScript("OnUpdate", function(self, elapsed)
        if self.fullText and self.fullText ~= "" then KickHeight(self.edit) end
        if self.bottomFrames then
            self.scroll:UpdateScrollChildRect()
            SetScroll(self.scroll:GetVerticalScrollRange())
            self.bottomFrames = self.bottomFrames > 1 and (self.bottomFrames - 1) or nil
            self.followCursor = nil
        elseif self.followCursor and self.cursorY then
            -- Keep the cursor line in view, moving the least needed (one line of margin).
            self.followCursor = nil
            local sc = self.scroll
            local height, range, pos = sc:GetHeight(), sc:GetVerticalScrollRange(), sc:GetVerticalScroll()
            local top, bottom = self.cursorY, self.cursorY + (self.cursorH or 12)
            local target = pos
            if top < pos then
                target = top
            elseif bottom > pos + height then
                target = bottom - height
            end
            target = math.max(0, math.min(range, target))
            if target ~= pos then
                SetScroll(target)
            end
        end
        local count = GetClipboardCopyCount()
        if count ~= self.lastCount then
            self.lastCount = count
            ShowNote(T("Copied to the clipboard"))
        end
        if self.noteTime then
            self.noteTime = self.noteTime - elapsed
            if self.noteTime <= 0 then
                self.noteTime = nil
                self.note:SetAlpha(0)
                self.hint:SetAlpha(1)
            else
                self.hint:SetAlpha(0)
                self.note:SetAlpha(math.min(1, self.noteTime / 0.5))
            end
        end
        if CopyMode.pending > 0 and not self.newBar:IsShown() then
            self.liveWait = (self.liveWait or 0) + elapsed
            if self.liveWait >= LIVE_BATCH_DELAY then
                self.liveWait = 0
                -- Live only when it can't disturb anything: at the bottom and nothing clicked or selected.
                if AtBottom() and not UserIsBusy() then
                    Refresh(false)
                else
                    UpdateNewBar()
                end
            end
        end
    end)

    tinsert(UISpecialFrames, "DragonUI_ChatCopyMode")
    -- However it closes (Esc, X, double-click again), drop the big text so it doesn't sit in memory.
    f:SetScript("OnHide", function(self)
        self.edit:ClearFocus()
        self.edit:SetText("")
        self.fullText = nil
        CopyMode.chatFrame = nil
        CopyMode.pending = 0
        RestoreChatText()
    end)

    CopyMode.frame = f
    return f
end

local function HookChatFrame(cf)
    if CopyMode.hooked[cf] then return end
    CopyMode.hooked[cf] = true
    hooksecurefunc(cf, "AddMessage", function(self)
        if CopyMode.chatFrame == self and CopyMode.frame:IsShown() then
            CopyMode.pending = CopyMode.pending + 1
        end
    end)
end

-- ============================================================================
-- OPEN / CLOSE
-- ============================================================================

function RestoreChatText()
    local cf = CopyMode.hiddenFrame
    if cf then
        cf:SetAlpha(CopyMode.hiddenAlpha or 1)
        CopyMode.hiddenFrame, CopyMode.hiddenAlpha = nil, nil
    end
end

function CopyMode.Open(chatFrame)
    if not chatFrame then return end
    local f = CopyMode.frame or CreateOverlay()
    -- A folded Tracker Window opens first, so the alpha saved below is the visible one.
    if addon.ChatTrackerRestore then addon.ChatTrackerRestore(chatFrame) end
    -- The real chat text showed through the overlay as doubled "ghost" lines; hide it while copying.
    RestoreChatText()
    CopyMode.hiddenFrame, CopyMode.hiddenAlpha = chatFrame, chatFrame:GetAlpha()
    chatFrame:SetAlpha(0)
    CopyMode.chatFrame = chatFrame
    HookChatFrame(chatFrame)
    f.lastCount = GetClipboardCopyCount()
    f.noteTime = nil
    f.note:SetAlpha(0)
    f.hint:SetAlpha(1)
    Layout()
    f:Show()
    Refresh(false)
    f.edit:SetFocus()
end

function CopyMode.Close()
    if CopyMode.frame then
        CopyMode.frame:Hide()
    end
end

function CopyMode.Toggle(chatFrame)
    if CopyMode.frame and CopyMode.frame:IsShown() and CopyMode.chatFrame == chatFrame then
        CopyMode.Close()
    else
        CopyMode.Open(chatFrame)
    end
end

-- chatmods.lua calls this from its double-click / "Copy Text" handler; returning true means copy mode took over.
function addon.ChatCopyMode(tab)
    if not NATIVE then return false end
    local id = tab and tab.GetID and tab:GetID()
    local cf = id and _G[format("ChatFrame%d", id)]
    if not cf or cf == ChatFrame2 then return false end -- the combat log isn't a normal message frame
    CopyMode.Toggle(cf)
    return true
end

-- Clicking another tab while copying moves copy mode to that window.
if NATIVE then
    hooksecurefunc("FCF_Tab_OnClick", function(tab, button)
        if button == "RightButton" then return end
        if CopyMode.frame and CopyMode.frame:IsShown() then
            local cf = _G[format("ChatFrame%d", tab:GetID())]
            if cf and cf ~= CopyMode.chatFrame and cf ~= ChatFrame2 then
                CopyMode.Open(cf)
            elseif cf == ChatFrame2 then
                CopyMode.Close()
            end
        end
    end)
end

-- ============================================================================
-- CHATTER PICKS (so Chatter can be turned off): scrollback, editbox history, short channel names.
-- All three stand down while Chatter itself is loaded (no double rewriting); history is imported from it once.
-- ============================================================================

local SCROLLBACK_LINES = 250 -- Chatter's default; Blizzard keeps 128

local function ChatterLoaded()
    return IsAddOnLoaded and IsAddOnLoaded("Chatter")
end

local function EachChatFrame(fn)
    for i = 1, NUM_CHAT_WINDOWS do
        local cf = _G["ChatFrame" .. i]
        if cf and cf ~= ChatFrame2 then fn(cf, i) end
    end
end

-- Scrollback. SetMaxLines empties the window in this client, so keep what's there and put it back.
local function ApplyScrollback()
    EachChatFrame(function(cf)
        if cf:GetMaxLines() >= SCROLLBACK_LINES then return end
        local keep = {}
        for i = 1, (cf:GetNumMessages() or 0) do
            local text, _, typeID = cf:GetMessageInfo(i)
            if text then keep[#keep + 1] = { text, typeID } end
        end
        cf:SetMaxLines(SCROLLBACK_LINES)
        for _, m in ipairs(keep) do
            local info
            for _, ti in pairs(ChatTypeInfo) do
                if ti.id == m[2] then info = ti break end
            end
            if info then
                cf:AddMessage(m[1], info.r, info.g, info.b, info.id)
            else
                cf:AddMessage(m[1])
            end
        end
    end)
end

-- Editbox history: plain Up/Down browse it (stock needs Alt), and it's remembered across logouts in DragonUI's
-- account-wide data (shared by all characters, per machine like the rest of WTF).
local historyLoading = false

local function HistoryStore()
    local g = addon.db and addon.db.global
    if not g then return nil end
    g.chatHistory = g.chatHistory or {}
    return g.chatHistory
end

local function ImportChatterHistory(store)
    if #store > 0 then return end
    local ns = _G.ChatterDB and ChatterDB.namespaces and ChatterDB.namespaces["Editbox History"]
    local realm = ns and ns.realm and ns.realm[GetRealmName()]
    local old = realm and realm.history
    if type(old) ~= "table" then return end
    for _, line in ipairs(old) do
        store[#store + 1] = line
    end
end

local function ApplyHistory(skipChatter)
    local store = HistoryStore()
    if not store then return end
    ImportChatterHistory(store)
    if skipChatter then return end
    EachChatFrame(function(cf, i)
        local box = _G["ChatFrame" .. i .. "EditBox"]
        if not box then return end
        box:SetAltArrowKeyMode(false)
        historyLoading = true
        for _, line in ipairs(store) do
            box:AddHistoryLine(line)
        end
        historyLoading = false
        hooksecurefunc(box, "AddHistoryLine", function(self, line)
            if historyLoading or not line or line == "" then return end
            if store[#store] == line then return end
            store[#store + 1] = line
            local max = self:GetHistoryLines() or 32
            while #store > max do table.remove(store, 1) end
        end)
    end)
end

-- Short channel names: [Guild] -> [G], [1. General - Kezan] -> [1. General], whispers -> [W:From]/[W:To].
local SHORT = {
    ["Guild"] = "G", ["Officer"] = "O", ["Party"] = "P", ["Party Leader"] = "PL", ["Dungeon Guide"] = "DG",
    ["Raid"] = "R", ["Raid Leader"] = "RL", ["Battleground"] = "BG", ["Battleground Leader"] = "BL",
}

local function ShortChannel(link, full, num, name)
    if num and num ~= "" then
        -- numbered channel: keep the number and name, drop the zone (" - Kezan")
        return format("|Hchannel:%s|h[%s%s]|h ", link, num, (gsub(name, " %- .*$", "")))
    end
    local short = SHORT[name]
    return short and format("|Hchannel:%s|h[%s]|h ", link, short) or nil
end

local function Shorten(text)
    if type(text) ~= "string" then return text end
    text = gsub(text, "|Hchannel:(%S-)|h(%[([%d. ]*)([^%]]+)%])|h ", ShortChannel, 1)
    text = gsub(text, "%[Raid Warning%] ", "[RW] ", 1)
    text = gsub(text, "^To (|Hplayer.-|h):", "[W:To] %1:", 1)
    text = gsub(text, "^(|Hplayer.-|h) whispers:", "[W:From] %1:", 1)
    return text
end

local function ApplyChannelNames()
    EachChatFrame(function(cf)
        if cf.DragonUIShortNames then return end
        cf.DragonUIShortNames = true
        local orig = cf.AddMessage
        cf.AddMessage = function(self, text, ...)
            return orig(self, Shorten(text), ...)
        end
    end)
end

-- Scrollback as early as possible (before the login messages arrive); the rest once saved data is loaded.
if not ChatterLoaded() then
    ApplyScrollback()
    ApplyChannelNames()
end

local picks = CreateFrame("Frame")
picks:RegisterEvent("PLAYER_LOGIN")
picks:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    local chatter = ChatterLoaded()
    if not chatter then
        ApplyScrollback()     -- in case Chatter was turned off after this file loaded
        ApplyChannelNames()
    end
    ApplyHistory(chatter)     -- imports Chatter's saved history once either way
end)

-- ============================================================================
-- TRACKER WINDOW STYLE (chatStyle "tracker")
-- The chat window wears the quest tracker's window (objectivetracker.lua): tooltip backdrop in the tracker's blue,
-- the blue gradient title bar and a 3 px scroll position bar. Blizzard's own tabs stay, so docking, new-message
-- flashing, the right-click menu and drag-to-undock all keep working; only their art goes, so they read as text on
-- the title bar, the selected one brighter. Opacity follows the tracker's window opacity so the two always match.
-- ============================================================================

local TRACKER_BACKDROP = {
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
}
local PANEL_SIDE = 6     -- backdrop reaches this far past the chat frame's left/right
local PANEL_BOTTOM = 5   -- and below it (the bottom editbox starts 6 below the frame)
local TITLE_MID = 12     -- fallback: tab text centre above the chat frame's top (FloatingChatFrame.xml), until measured
local BAR_W = 3
local TAB_ART = {
    "leftTexture", "middleTexture", "rightTexture",
    "leftSelectedTexture", "middleSelectedTexture", "rightSelectedTexture",
    "leftHighlightTexture", "middleHighlightTexture", "rightHighlightTexture",
}
local TAB_IDLE = { 0.62, 0.62, 0.62 }
local TAB_SELECTED = { 1, 0.82, 0 } -- the tracker title's gold

local Tracker = { on = false, hooked = false, blizzArt = {} }

-- Title font size, bar height, text inset: taken from the tracker so the two title bars always match.
local function TitleStyle()
    local ot = addon.ObjectiveTracker
    if ot and ot.TitleStyle then return ot.TitleStyle() end
    return 14, 28, 8
end

local tabFont
local function TabFont()
    if not tabFont then tabFont = CreateFont("DragonUI_ChatTabFont") end
    local path, _, flags = GameFontNormal:GetFont()
    tabFont:SetFont(path, (TitleStyle()), flags)
    return tabFont
end

-- Where the tab text really sits, from its own rect (the tab layout differs docked/undocked/combat log); the
-- fallback covers the moment before layout, and the panel re-lays on every show.
local function TitleMid(cf)
    local tab = _G[cf:GetName() .. "Tab"]
    local fs = tab and tab:GetFontString()
    local top, bottom, cfTop = fs and fs:GetTop(), fs and fs:GetBottom(), cf:GetTop()
    if top and bottom and cfTop then return (top + bottom) / 2 - cfTop end
    return nil
end

local function TrackerAlpha()
    local qt = addon.db and addon.db.profile and addon.db.profile.questtracker
    return (qt and tonumber(qt.window_alpha)) or 0.75
end

-- The combat log's filter bar sits between its tab and the frame. Blizzard hides it whenever the combat log isn't
-- the selected window, so its IsShown can't be asked; it is up exactly when this panel is (both follow ChatFrame2).
local function ExtraTop(cf)
    local bar = _G.CombatLogQuickButtonFrame_Custom
    if IsCombatLog and IsCombatLog(cf) and bar then
        return bar:GetHeight() or 0
    end
    return 0
end

local function EachFloatingChat(fn)
    for _, name in pairs(CHAT_FRAMES or {}) do
        local cf = _G[name]
        if cf then fn(cf) end
    end
end

local function TabSelected(cf)
    if cf.isDocked then
        return FCFDock_GetSelectedWindow and GENERAL_CHAT_DOCK and FCFDock_GetSelectedWindow(GENERAL_CHAT_DOCK) == cf
    end
    return true
end

local function ColorTab(tab, selected)
    local text = tab and tab.GetFontString and tab:GetFontString()
    if not text then return end
    local c = tab.selectedColorTable -- whisper/conversation tabs keep their colour
    if selected then
        if c then text:SetTextColor(c.r, c.g, c.b) else text:SetTextColor(TAB_SELECTED[1], TAB_SELECTED[2], TAB_SELECTED[3]) end
    elseif c then
        text:SetTextColor(c.r * 0.65, c.g * 0.65, c.b * 0.65)
    else
        text:SetTextColor(TAB_IDLE[1], TAB_IDLE[2], TAB_IDLE[3])
    end
end

-- Approximate (messages, not wrapped lines), which is all a 3 px position hint needs.
local function UpdateBar(cf)
    local panel = cf.DragonUITrackerPanel
    if not (panel and panel:IsShown()) then return end
    local bar = panel.bar
    if cf.DragonUIMinimized then bar:Hide() return end
    local total = cf:GetNumMessages() or 0
    local shown = cf:GetNumLinesDisplayed() or 0
    if total == 0 or total <= shown then bar:Hide() return end
    local viewH = cf:GetHeight() or 0
    local h = math.max(8, viewH * shown / total)
    local frac = (cf:GetCurrentScroll() or 0) / math.max(1, total - shown)
    if frac > 1 then frac = 1 end
    bar:ClearAllPoints()
    bar:SetPoint("BOTTOMRIGHT", cf, "BOTTOMRIGHT", PANEL_SIDE - 4 - 1, (viewH - h) * frac)
    bar:SetHeight(h)
    bar:Show()
end

-- Minimize (step 3): the window folds to its title bar. Docked windows fold together (one window to the eye);
-- an undocked one on its own. Remembered in the shared DragonUI profile, like the tracker's collapse.
local BLUE_BUTTONS = "Interface\\Buttons\\UI-Panel-"
local SetMinimized -- defined after LayoutPanel; the button's OnClick needs it

local function GroupKey(cf)
    return cf.isDocked and "dock" or cf:GetName()
end

local function MinStore()
    local p = addon.db and addon.db.profile
    local c = p and p.modules and p.modules.chatmods
    if not c then return {} end
    c.trackerMinimized = c.trackerMinimized or {}
    return c.trackerMinimized
end

local function IsMinimized(cf)
    return Tracker.on and MinStore()[GroupKey(cf)] == true
end

local function GroupFrames(cf)
    if cf.isDocked and GENERAL_CHAT_DOCK and GENERAL_CHAT_DOCK.DOCKED_CHAT_FRAMES then
        return GENERAL_CHAT_DOCK.DOCKED_CHAT_FRAMES
    end
    return { cf }
end

local function SkinMinButton(button, minimized)
    local name = minimized and "ExpandButton" or "CollapseButton"
    local function skin(tex, file, blend)
        tex:SetTexture(BLUE_BUTTONS .. file)
        tex:SetTexCoord(0, 1, 0, 1)
        tex:SetAllPoints(button)
        tex:SetBlendMode(blend or "BLEND")
    end
    skin(button:GetNormalTexture(), name .. "-Up")
    skin(button:GetPushedTexture(), name .. "-Down")
    skin(button:GetHighlightTexture(), "MinimizeButton-Highlight", "ADD")
end

local function EnsurePanel(cf)
    local panel = cf.DragonUITrackerPanel
    if panel then return panel end
    -- Not a child of the chat frame: copy mode hides the chat text with cf:SetAlpha(0), which would take the panel
    -- (title bar, tabs' backing) with it. It follows the frame's show/hide instead (hooks below).
    panel = CreateFrame("Frame", nil, UIParent)
    -- LOW like the tracker (and the chat frame while styled, see StyleFrame): a bottom-of-screen floor such as
    -- Btex lives on BACKGROUND and used to cover the chat's lower half.
    panel:SetFrameStrata("LOW")
    panel:SetFrameLevel(math.max(0, cf:GetFrameLevel() - 1))
    panel:SetBackdrop(TRACKER_BACKDROP)

    -- Same layer as the tracker's title bar (BACKGROUND, under the backdrop), so both look alike at any opacity:
    -- at full opacity the backdrop covers most of the gradient and the bar reads as dark navy (Merlin's pick).
    local title = panel:CreateTexture(nil, "BACKGROUND")
    title:SetTexture(1, 1, 1, 1) -- gradient colour set in LayoutPanel (Window Colour)
    title:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
    title:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -4)
    panel.title = title

    local bar = panel:CreateTexture(nil, "ARTWORK")
    bar:SetTexture(1, 1, 1, 1) -- colour set in LayoutPanel (Window Colour)
    bar:SetWidth(BAR_W)
    bar:Hide()
    panel.bar = bar

    -- The tracker's collapse/expand button, same art and size, at the bar's right end. LOW strata like the tabs so
    -- the dock (which sits over the bar) can't swallow its clicks.
    local min = CreateFrame("Button", nil, panel)
    min:SetFrameStrata("LOW")
    min:SetFrameLevel(20)
    min:SetSize(22, 22)
    min:SetPoint("RIGHT", title, "RIGHT", -4, 0)
    min:SetNormalTexture(BLUE_BUTTONS .. "CollapseButton-Up")
    min:SetPushedTexture(BLUE_BUTTONS .. "CollapseButton-Down")
    min:SetHighlightTexture(BLUE_BUTTONS .. "MinimizeButton-Highlight")
    min:SetScript("OnClick", function() SetMinimized(cf, not IsMinimized(cf)) end)
    panel.min = min

    cf.DragonUITrackerPanel = panel
    -- Hooked once; they only act while the panel is shown.
    cf:HookScript("OnMessageScrollChanged", UpdateBar)
    cf:HookScript("OnSizeChanged", UpdateBar)
    cf:HookScript("OnShow", function(self)
        -- Folded: Blizzard's dock re-shows the selected window on every tab update; it stays hidden.
        if self.DragonUIMinimized then self:Hide() return end
        if Tracker.on then
            panel:Show()
            if Tracker.layout then Tracker.layout(self) end -- re-measure the tab text now it's laid out
        end
        UpdateBar(self)
    end)
    -- A folded window's panel stays up as its title bar.
    cf:HookScript("OnHide", function(self)
        if not self.DragonUIMinimized then panel:Hide() end
    end)
    hooksecurefunc(cf, "AddMessage", function(self)
        UpdateBar(self)
        -- Folded windows still count as shown, so Blizzard never flashes them; flash the tab here (not the combat
        -- log, which would never stop).
        if self.DragonUIMinimized and FCF_StartAlertFlash and not (IsCombatLog and IsCombatLog(self)) then
            local tab = _G[self:GetName() .. "Tab"]
            if tab and not tab.alerting then FCF_StartAlertFlash(self) end
        end
    end)
    return panel
end

local function LayoutPanel(cf)
    local panel = EnsurePanel(cf)
    local _, barH = TitleStyle()
    local mid = TitleMid(cf) or (TITLE_MID + ExtraTop(cf))
    panel.title:SetHeight(barH)
    panel:ClearAllPoints()
    -- The bar is centred on the tab text; the backdrop's 4 px inset sits above it.
    local top = mid + barH / 2 + 4
    panel:SetPoint("TOPLEFT", cf, "TOPLEFT", -PANEL_SIDE, top)
    if cf.DragonUIMinimized then
        -- Folded: just the title bar (backdrop insets above and below it).
        panel:SetPoint("TOPRIGHT", cf, "TOPRIGHT", PANEL_SIDE, top)
        panel:SetHeight(barH + 8)
    else
        panel:SetPoint("BOTTOMRIGHT", cf, "BOTTOMRIGHT", PANEL_SIDE, -PANEL_BOTTOM)
    end
    SkinMinButton(panel.min, cf.DragonUIMinimized)
    -- Colours from the tracker (Window Colour: Blue or Class colour), so both panels always match.
    local alpha = TrackerAlpha()
    local br, bg, bb, er, eg, eb, tr, tg, tb = 0.02, 0.05, 0.12, 0.35, 0.55, 0.9, 0.2, 0.4, 0.85
    local ot = addon.ObjectiveTracker
    if ot and ot.WindowColors then br, bg, bb, er, eg, eb, tr, tg, tb = ot.WindowColors() end
    panel:SetBackdropColor(br, bg, bb, alpha)
    panel:SetBackdropBorderColor(er, eg, eb, math.min(1, alpha + 0.2))
    panel.title:SetGradientAlpha("HORIZONTAL", tr, tg, tb, 0.6, tr, tg, tb, 0.08)
    panel.bar:SetVertexColor(er, eg, eb, 0.9)
    -- Docked windows that aren't selected are hidden; their panel waits for the frame's OnShow. A folded window's
    -- frame is hidden too, but the one that was showing keeps its panel as the title bar.
    if cf:IsShown() or (cf.DragonUIMinimized and cf.DragonUIMinWasShown) then panel:Show() else panel:Hide() end
    UpdateBar(cf)
end

-- Folding HIDES the chat frames (alpha 0 left inline icons such as the Blizzard tag on screen); the panel isn't their
-- child, so it stays up as the title bar of the one that was showing. Their OnShow hook keeps Blizzard from showing
-- them again while folded (it re-shows the selected window whenever the tabs update). Frame sizes don't change,
-- so the saved layout is untouched.
local function ApplyFrameMin(cf)
    local min = IsMinimized(cf)
    if min ~= (cf.DragonUIMinimized or false) then
        if min then
            cf.DragonUIMinWasShown = cf:IsShown() or nil -- its panel stays up as the folded title bar
            cf.DragonUIMinimized = true
            cf:Hide()
            -- The combat log's filter bar is parented to its TAB (Blizzard_CombatLog), so hiding the frame alone
            -- relies on Blizzard's OnHide; hide it directly too. Blizzard's OnShow brings it back on reopen.
            local quick = _G.CombatLogQuickButtonFrame_Custom
            if quick and IsCombatLog and IsCombatLog(cf) then quick:Hide() end
        else
            local show = cf.DragonUIMinWasShown
            cf.DragonUIMinimized, cf.DragonUIMinWasShown = nil, nil
            -- Docked frames are shown by the dock (selected one only), after the whole group is cleared.
            if show and not cf.isDocked then cf:Show() end
        end
    end
    if Tracker.on and cf.DragonUITrackerPanel then LayoutPanel(cf) end
end

function SetMinimized(cf, minimized)
    local frames = GroupFrames(cf)
    MinStore()[GroupKey(cf)] = minimized and true or nil
    -- Copy mode sits over the text; leave it before the text goes away.
    if minimized and CopyMode.frame and CopyMode.frame:IsShown() then CopyMode.Close() end
    for _, frame in pairs(frames) do ApplyFrameMin(frame) end
    if not minimized then
        if cf.isDocked and GENERAL_CHAT_DOCK and FCFDock_UpdateTabs then FCFDock_UpdateTabs(GENERAL_CHAT_DOCK, true) end
        for _, frame in pairs(frames) do
            local panel = frame.DragonUITrackerPanel
            if panel then
                if frame:IsShown() then panel:Show() else panel:Hide() end
            end
            -- Reopened: the window you now see has nothing unread.
            local tab = _G[frame:GetName() .. "Tab"]
            if frame:IsShown() and tab and tab.alerting and FCF_StopAlertFlash then FCF_StopAlertFlash(frame) end
        end
    end
end

-- Anything that brings chat back to the eye reopens a folded window.
function addon.ChatTrackerRestore(cf)
    if cf and IsMinimized(cf) then SetMinimized(cf, false) end
end

-- Blizzard's grey chat background (and the box behind the side buttons) fades in on hover; the panel replaces it.
local function SetBlizzardArt(cf, show)
    local name = cf:GetName()
    for _, key in pairs(CHAT_FRAME_TEXTURES or {}) do
        local tex = _G[name .. key]
        if tex then
            if show then
                local path = Tracker.blizzArt[tex]
                if path then tex:SetTexture(path) end
                Tracker.blizzArt[tex] = nil
            elseif Tracker.blizzArt[tex] == nil then
                Tracker.blizzArt[tex] = tex:GetTexture() or false
                tex:SetTexture(nil)
            end
        end
    end
end

local function StyleFrame(cf)
    local tab = _G[cf:GetName() .. "Tab"]
    -- A window that's always there keeps its text too; chatmods turns fading on (runs before the style does).
    cf:SetFading(not Tracker.on)
    -- Styled chat sits on LOW with the tracker, above any BACKGROUND floor (Btex); the template's layer comes back
    -- when the style goes off.
    if Tracker.on then
        cf.DragonUIOrigStrata = cf.DragonUIOrigStrata or cf:GetFrameStrata()
        cf:SetFrameStrata("LOW")
    elseif cf.DragonUIOrigStrata then
        cf:SetFrameStrata(cf.DragonUIOrigStrata)
        cf.DragonUIOrigStrata = nil
    end
    if Tracker.on then
        if tab then
            -- The tracker title's font and size (the template's is GameFontNormalSmall).
            tab:SetNormalFontObject(TabFont())
            for _, key in pairs(TAB_ART) do
                if tab[key] then tab[key]:SetAlpha(0) end
            end
            ColorTab(tab, TabSelected(cf))
        end
        LayoutPanel(cf)
        SetBlizzardArt(cf, false)
        ApplyFrameMin(cf) -- a window folded last session starts folded
    else
        if cf.DragonUITrackerPanel then cf.DragonUITrackerPanel:Hide() end
        SetBlizzardArt(cf, true)
        ApplyFrameMin(cf) -- style off: a folded window shows its text again
        if tab then
            tab:SetNormalFontObject(GameFontNormalSmall)
            for _, key in pairs(TAB_ART) do
                if tab[key] then tab[key]:SetAlpha(1) end
            end
            if FCFTab_UpdateColors then FCFTab_UpdateColors(tab, TabSelected(cf)) end
        end
    end
end

local function HookTracker()
    if Tracker.hooked then return end
    Tracker.hooked = true
    hooksecurefunc("FCFTab_UpdateColors", function(tab, selected)
        if Tracker.on then ColorTab(tab, selected) end
    end)
    -- Pop-out whisper windows are made on the fly.
    if FCF_OpenTemporaryWindow then
        hooksecurefunc("FCF_OpenTemporaryWindow", function()
            if Tracker.on then EachFloatingChat(StyleFrame) end
        end)
    end
    -- Reopen a folded window: Enter / reply / slash (the editbox opening), or a left-click on one of its tabs.
    hooksecurefunc("ChatEdit_ActivateChat", function(editBox)
        -- The editbox is a child of its (hidden, folded) chat frame, so it only appears once the window reopens;
        -- focus it again then. A post-hook, never a replacement: wrapping this would taint /cast typed in chat.
        if Tracker.on and editBox and editBox.chatFrame and IsMinimized(editBox.chatFrame) then
            addon.ChatTrackerRestore(editBox.chatFrame)
            editBox:SetFocus()
        end
    end)
    hooksecurefunc("FCF_Tab_OnClick", function(tab, button)
        if Tracker.on and button == "LeftButton" and tab then
            addon.ChatTrackerRestore(_G["ChatFrame" .. tab:GetID()])
        end
    end)
    -- Docking or undocking moves a window between groups; each takes its new group's state.
    local function regroup() if Tracker.on then EachFloatingChat(ApplyFrameMin) end end
    hooksecurefunc("FCFDock_AddChatFrame", regroup)
    hooksecurefunc("FCFDock_RemoveChatFrame", regroup)
    hooksecurefunc("FCFDock_SetPrimary", function() if Tracker.on then Tracker.InsetDock(true) end end)
    -- The combat log's filter bar comes with Blizzard_CombatLog, which can load after us.
    local f = CreateFrame("Frame")
    f:RegisterEvent("ADDON_LOADED")
    f:SetScript("OnEvent", function(_, _, name)
        if name == "Blizzard_CombatLog" and Tracker.on then EachFloatingChat(StyleFrame) end
    end)
end

-- Called by chatmods' ApplyChatStyle (and its restore) with whether the "tracker" style is chosen.
function addon.ApplyChatTrackerStyle(on)
    on = on and true or false
    addon.ChatTrackerStyleOn = on -- chatmods hides the side buttons while set
    if not on and not Tracker.on then return end
    Tracker.on = on
    if on then HookTracker() end
    EachFloatingChat(StyleFrame)
    Tracker.InsetDock(on)
    -- Tab widths follow their text, which just changed font.
    if GENERAL_CHAT_DOCK and FCFDock_UpdateTabs then FCFDock_UpdateTabs(GENERAL_CHAT_DOCK, true) end
    -- Rects settle after this frame's layout; measure the tab text again then.
    if on then Tracker.relayout:Show() end
end

-- The dock's right end (where the tab overflow arrow sits) stops short of the minimize button. Blizzard anchors it
-- in FCFDock_SetPrimary (BOTTOMRIGHT to the primary's TOPRIGHT, 0, 6); re-set after that runs.
function Tracker.InsetDock(on)
    local dock = GENERAL_CHAT_DOCK
    if not (dock and dock.primary) then return end
    dock:SetPoint("BOTTOMRIGHT", dock.primary, "TOPRIGHT", on and -26 or 0, 6)
    if FCFDock_UpdateTabs then FCFDock_UpdateTabs(dock, true) end
end

Tracker.layout = LayoutPanel
Tracker.relayout = CreateFrame("Frame")
Tracker.relayout:Hide()
Tracker.relayout:SetScript("OnUpdate", function(self)
    self:Hide()
    if not Tracker.on then return end
    EachFloatingChat(function(cf)
        if cf.DragonUITrackerPanel then LayoutPanel(cf) end
    end)
end)
