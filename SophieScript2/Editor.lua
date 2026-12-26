-- SophieScript2 / Editor.lua
--
-- The rotation editor.
--   Left:  the active rotation's entries in priority order.  Drag a spell,
--          item or macro from your action bars / spellbook / bags / macro
--          window onto the list to add it; drag rows to reorder; click to
--          select; right-click for copy / paste / duplicate / delete.
--   Right: the selected entry -- icon, key binding, enabled checkbox, and
--          its conditions (add / edit / remove).
--   Top:   pick, create, rename, duplicate or delete saved rotations.
--
-- Everything edits SS.db.rotations directly and then calls
-- SS.Rotation.Changed() (rebuilds SS.Triggers and re-reads key bindings).

local SS = _G.SophieScript2
local R = SS.Rotation

local E = {}
SS.Editor = E

local ROW_H = 46
local MAX_CONDS = 10
local LIST_W, LIST_H = 366, 486
local DETAIL_W = 400
local WIN_W, WIN_H = 812, 612

local DEFAULT_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local function backdrop(f, r, g, b, a)
	f:SetBackdrop({
		bgFile = "Interface\\Tooltip\\UI-Tooltip-Background",
		edgeFile = "Interface\\Tooltip\\UI-Tooltip-Border",
		tile = true, tileSize = 16, edgeSize = 12,
		insets = { left = 2, right = 2, top = 2, bottom = 2 },
	})
	f:SetBackdropColor(r, g, b, a)
	-- a solid fill under the border so text stays readable over the world
	local t = f:CreateTexture(nil, "ARTWORK")
	t:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -2)
	t:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -2, 2)
	t:SetColorTexture(r, g, b, 1)
end

-- cut a string to fit a single line of `width` pixels (rough char count)
local function clip(s, chars)
	if #s <= chars then return s end
	return s:sub(1, chars - 3) .. "..."
end

-- ── window ─────────────────────────────────────────────────────────────────
local win = CreateFrame("Frame", "SophieScript2Editor", UIParent, "BackdropTemplate")
win:SetSize(WIN_W, WIN_H)
win:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
backdrop(win, 0.05, 0.05, 0.07, 0.95)
win:SetMovable(true)
win:EnableMouse(true)
win:RegisterForDrag("LeftButton")
win:SetScript("OnDragStart", win.StartMoving)
win:SetScript("OnDragStop", function(self)
	self:StopMovingOrSizing()
	if SS.db then
		local point, _, relPoint, x, y = self:GetPoint()
		SS.db.editorPos = { point = point, relPoint = relPoint, x = x, y = y }
	end
end)
win:SetFrameStrata("HIGH")
win:Hide()
tinsert(UISpecialFrames, "SophieScript2Editor")

local title = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("TOPLEFT", win, "TOPLEFT", 14, -10)
title:SetText("SophieScript2 — Rotation Editor")

local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", win, "TOPRIGHT", 2, 2)
close:SetScript("OnClick", function() win:Hide() end)

-- ── toolbar ────────────────────────────────────────────────────────────────
local rotBtn = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
rotBtn:SetSize(250, 24)
rotBtn:SetPoint("TOPLEFT", win, "TOPLEFT", 14, -34)
rotBtn:SetText("Rotation")
rotBtn:SetScript("OnClick", function(self) E.RotationMenu(self) end)

local enabledCb = CreateFrame("CheckButton", nil, win, "UICheckButtonTemplate")
enabledCb:SetPoint("TOPLEFT", win, "TOPLEFT", 280, -31)
enabledCb:SetSize(22, 22)
enabledCb.text = enabledCb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
enabledCb.text:SetPoint("LEFT", enabledCb, "RIGHT", 2, 0)
enabledCb.text:SetText("Rotation on")
enabledCb:SetScript("OnClick", function(self)
	SS.SetEnabled(self:GetChecked() and true or false)
end)

-- pool of abilities: add any spell the addon knows about, even one that is
-- not currently in the rotation (so a deleted ability can be brought back,
-- and the same spell can be added twice with different conditions)
local addBtn = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
addBtn:SetSize(110, 24)
addBtn:SetPoint("TOPLEFT", win, "TOPLEFT", 452, -34)
addBtn:SetText("Add ability")
addBtn:SetScript("OnClick", function(self) E.AbilityMenu(self) end)

local sep = win:CreateTexture(nil, "ARTWORK")
sep:SetPoint("TOPLEFT", win, "TOPLEFT", 12, -62)
sep:SetSize(WIN_W - 24, 1)
sep:SetColorTexture(1, 1, 1, 0.12)

-- ── left: the entry list ───────────────────────────────────────────────────
local scroll = CreateFrame("ScrollFrame", "SS2EditorScroll", win, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", win, "TOPLEFT", 12, -68)
scroll:SetSize(LIST_W, LIST_H)
local scrollChild = CreateFrame("Frame", nil, scroll)
scrollChild:SetSize(LIST_W - 16, 1)
scroll:SetScrollChild(scrollChild)
scroll:SetScript("OnMouseWheel", function(self, delta)
	local cur = self:GetVerticalScroll()
	local max = math.max(0, (self:GetScrollChild():GetHeight() or 0) - LIST_H)
	self:SetVerticalScroll(math.min(max, math.max(0, cur - delta * ROW_H)))
end)

local emptyText = scrollChild:CreateFontString(nil, "OVERLAY", "GameFontDisable")
emptyText:SetPoint("TOP", scrollChild, "TOP", 0, -30)
emptyText:SetWidth(LIST_W - 30)
emptyText:SetJustifyH("CENTER")
emptyText:SetText("No entries yet.\n\nDrag a spell, item or macro from your action bars, spellbook, bags or macro window and drop it here.")

-- insertion indicator shown while dragging a row
local dragLine = scrollChild:CreateTexture(nil, "OVERLAY")
dragLine:SetSize(LIST_W - 20, 2)
dragLine:SetColorTexture(1.0, 0.82, 0.0, 0.9)
dragLine:Hide()

local rows = {}
local function makeRow(i)
	local row = CreateFrame("Button", nil, scrollChild)
	row:SetSize(LIST_W - 20, ROW_H - 2)
	row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -(i - 1) * ROW_H)
	row:EnableMouse(true)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

	row.bg = row:CreateTexture(nil, "BACKGROUND")
	row.bg:SetAllPoints()
	row.bg:SetColorTexture(0.12, 0.12, 0.14, 0.55)

	row.sel = row:CreateTexture(nil, "BORDER")
	row.sel:SetAllPoints()
	row.sel:SetColorTexture(0.25, 0.45, 0.75, 0.35)
	row.sel:Hide()

	row.live = row:CreateTexture(nil, "ARTWORK")
	row.live:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
	row.live:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
	row.live:SetWidth(3)
	row.live:SetColorTexture(0.25, 0.9, 0.25, 0.95)
	row.live:Hide()

	-- drag handle: three little lines
	row.handle = CreateFrame("Frame", nil, row)
	row.handle:SetPoint("LEFT", row, "LEFT", 6, 0)
	row.handle:SetSize(8, 14)
	for k = 1, 3 do
		local t = row.handle:CreateTexture(nil, "ARTWORK")
		t:SetSize(8, 1)
		t:SetPoint("TOPLEFT", row.handle, "TOPLEFT", 0, -(k - 1) * 5)
		t:SetColorTexture(0.75, 0.75, 0.75, 0.7)
	end

	row.cb = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
	row.cb:SetSize(20, 20)
	row.cb:SetPoint("LEFT", row, "LEFT", 20, 0)
	row.cb:SetScript("OnClick", function(self)
		local e = row.entry
		if not e then return end
		e.enabled = self:GetChecked() and true or false
		R.Changed()
		E.Refresh()
	end)

	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(32, 32)
	row.icon:SetPoint("LEFT", row, "LEFT", 46, 0)
	row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

	row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.name:SetPoint("TOPLEFT", row, "TOPLEFT", 84, -5)
	row.name:SetWidth(200)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)

	row.sub = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	row.sub:SetPoint("TOPLEFT", row, "TOPLEFT", 84, -23)
	row.sub:SetWidth(204)
	row.sub:SetJustifyH("LEFT")
	row.sub:SetWordWrap(false)

	local function tinyBtn(text, x, onClick)
		local b = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		b:SetSize(18, 18)
		b:SetPoint("RIGHT", row, "RIGHT", x, 0)
		b:SetText(text)
		b:SetScript("OnClick", onClick)
		return b
	end
	row.up = tinyBtn("^", -4, function()
		if row.index and row.index > 1 then E.Move(row.index, row.index - 1) end
	end)
	row.down = tinyBtn("v", -24, function()
		local n = #(R.Entries())
		if row.index and row.index < n then E.Move(row.index, row.index + 1) end
	end)

	row:SetScript("OnClick", function(self, button)
		if not self.entry then return end
		if button == "RightButton" then
			E.EntryMenu(self)
		else
			E.Select(self.entry)
		end
	end)
	row:SetScript("OnMouseDown", function(self, button)
		if button == "LeftButton" and self.entry then E.BeginDrag(self) end
	end)
	row:SetScript("OnReceiveDrag", function(self)
		E.DropCursor(self.index)
	end)
	row:SetScript("OnEnter", function(self)
		if not self.entry then return end
		GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
		GameTooltip:AddLine(self.entry.name or "?")
		GameTooltip:AddLine(R.CondSummary(self.entry), 0.8, 0.8, 0.8, true)
		local key = SS.Bridge.KeyFor(self.index)
		local r = SS.Bridge.read and SS.Bridge.read[self.index]
		GameTooltip:AddLine("Key: " .. tostring(key or "-") .. "  (" .. tostring(r and r.src or "none") .. ")", 0.6, 0.9, 0.6)
		GameTooltip:AddLine("Drag to reorder. Right-click for copy / paste / delete.", 0.6, 0.6, 0.6)
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)

	rows[i] = row
	return row
end
for i = 1, R.MAX do makeRow(i) end

-- drop onto the empty list area = append
scroll:SetScript("OnReceiveDrag", function() E.DropCursor(nil) end)

-- ── right: details ─────────────────────────────────────────────────────────
local detail = CreateFrame("Frame", nil, win, "BackdropTemplate")
detail:SetPoint("TOPLEFT", win, "TOPLEFT", 400, -68)
detail:SetSize(DETAIL_W, LIST_H)
backdrop(detail, 0.09, 0.09, 0.11, 0.92)

local dIcon = detail:CreateTexture(nil, "ARTWORK")
dIcon:SetSize(44, 44)
dIcon:SetPoint("TOPLEFT", detail, "TOPLEFT", 12, -10)
dIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
dIcon:Hide()

local dName = detail:CreateFontString(nil, "OVERLAY", "GameFontNormal")
dName:SetPoint("TOPLEFT", detail, "TOPLEFT", 64, -14)
dName:SetWidth(320)
dName:SetJustifyH("LEFT")
dName:SetText("")

local dKind = detail:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
dKind:SetPoint("TOPLEFT", detail, "TOPLEFT", 64, -34)
dKind:SetWidth(320)
dKind:SetJustifyH("LEFT")
dKind:SetText("")

local dKey = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dKey:SetPoint("TOPLEFT", detail, "TOPLEFT", 12, -64)
dKey:SetWidth(280)
dKey:SetJustifyH("LEFT")
dKey:SetText("")

local rebindBtn = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
rebindBtn:SetSize(96, 22)
rebindBtn:SetPoint("TOPRIGHT", detail, "TOPRIGHT", -12, -58)
rebindBtn:SetText("Re-scan keys")
rebindBtn:SetScript("OnClick", function()
	SS.Bridge:ReadBindings(true)
	E.Refresh()
end)

local dEnabled = CreateFrame("CheckButton", nil, detail, "UICheckButtonTemplate")
dEnabled:SetPoint("TOPLEFT", detail, "TOPLEFT", 8, -82)
dEnabled:SetSize(22, 22)
dEnabled.text = dEnabled:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
dEnabled.text:SetPoint("LEFT", dEnabled, "RIGHT", 2, 0)
dEnabled.text:SetText("Enabled")
dEnabled:SetScript("OnClick", function(self)
	local e = E.selected
	if not e then return end
	e.enabled = self:GetChecked() and true or false
	R.Changed()
	E.Refresh()
end)

local condHeader = detail:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
condHeader:SetPoint("TOPLEFT", detail, "TOPLEFT", 12, -112)
condHeader:SetText("Conditions (all must be true)")

-- condition rows -----------------------------------------------------------
local condRows = {}
local function makeCondRow(i)
	local cr = CreateFrame("Frame", nil, detail)
	cr:SetSize(DETAIL_W - 24, 24)
	cr:SetPoint("TOPLEFT", detail, "TOPLEFT", 12, -132 - (i - 1) * 26)

	cr.label = cr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	cr.label:SetPoint("LEFT", cr, "LEFT", 0, 0)
	cr.label:SetWidth(122)
	cr.label:SetJustifyH("LEFT")

	cr.numBox = CreateFrame("EditBox", nil, cr, "InputBoxTemplate")
	cr.numBox:SetSize(48, 20)
	cr.numBox:SetPoint("LEFT", cr, "LEFT", 126, 0)
	cr.numBox:SetAutoFocus(false)
	cr.numBox:SetFontObject("ChatFontNormal")
	cr.numBox:SetTextInsets(0, 0, 0, 0)
	cr.numBox:SetNumeric(true)
	cr.numBox:SetMaxLetters(4)
	cr.numBox:SetScript("OnEnterPressed", function(self) E.CommitCondNum(self) self:ClearFocus() end)
	cr.numBox:SetScript("OnEditFocusLost", function(self) E.CommitCondNum(self) end)
	cr.numBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

	cr.numSuffix = cr:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	cr.numSuffix:SetPoint("LEFT", cr, "LEFT", 180, 0)
	cr.numSuffix:SetWidth(60)
	cr.numSuffix:SetJustifyH("LEFT")

	cr.spellBox = CreateFrame("EditBox", nil, cr, "InputBoxTemplate")
	cr.spellBox:SetSize(150, 20)
	cr.spellBox:SetPoint("LEFT", cr, "LEFT", 126, 0)
	cr.spellBox:SetAutoFocus(false)
	cr.spellBox:SetFontObject("ChatFontNormal")
	cr.spellBox:SetTextInsets(0, 0, 0, 0)
	cr.spellBox:SetMaxLetters(40)
	cr.spellBox:SetScript("OnEnterPressed", function(self) E.CommitCondSpell(self) self:ClearFocus() end)
	cr.spellBox:SetScript("OnEditFocusLost", function(self) E.CommitCondSpell(self) end)
	cr.spellBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	cr.spellBox:SetScript("OnReceiveDrag", function(self) E.DropCondSpell(self) end)

	cr.spellIcon = cr:CreateTexture(nil, "ARTWORK")
	cr.spellIcon:SetSize(18, 18)
	cr.spellIcon:SetPoint("LEFT", cr, "LEFT", 280, 0)
	cr.spellIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

	cr.del = CreateFrame("Button", nil, cr, "UIPanelButtonTemplate")
	cr.del:SetSize(20, 20)
	cr.del:SetPoint("RIGHT", cr, "RIGHT", -2, 0)
	cr.del:SetText("x")
	cr.del:SetScript("OnClick", function()
		local e, c = E.selected, cr.cond
		if not e or not c then return end
		for k, cc in ipairs(e.conds) do
			if cc == c then table.remove(e.conds, k) break end
		end
		R.Changed()
		E.Refresh()
	end)

	condRows[i] = cr
	return cr
end
for i = 1, MAX_CONDS do makeCondRow(i) end

local addCondBtn = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
addCondBtn:SetSize(140, 22)
addCondBtn:SetPoint("TOPLEFT", detail, "TOPLEFT", 12, -132 - MAX_CONDS * 26 - 4)
addCondBtn:SetText("Add condition...")
addCondBtn:SetScript("OnClick", function(self) E.CondMenu(self) end)

local copyBtn = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
copyBtn:SetSize(84, 22)
copyBtn:SetPoint("TOPLEFT", detail, "TOPLEFT", 12, -132 - MAX_CONDS * 26 - 34)
copyBtn:SetText("Copy")
copyBtn:SetScript("OnClick", function() E.CopySelected() end)

local pasteBtn = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
pasteBtn:SetSize(84, 22)
pasteBtn:SetPoint("LEFT", copyBtn, "RIGHT", 6, 0)
pasteBtn:SetText("Paste below")
pasteBtn:SetScript("OnClick", function() E.PasteBelow() end)

local delBtn = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
delBtn:SetSize(84, 22)
delBtn:SetPoint("LEFT", pasteBtn, "RIGHT", 6, 0)
delBtn:SetText("Delete")
delBtn:SetScript("OnClick", function() E.DeleteSelected() end)

local dHint = detail:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
dHint:SetPoint("TOPLEFT", detail, "TOPLEFT", 12, -14)
dHint:SetWidth(DETAIL_W - 24)
dHint:SetJustifyH("LEFT")
dHint:SetText("Select an entry on the left to edit it.\n\nDrag a spell, item or macro from your action bars or spellbook onto the list to add one.")

-- ── footer ─────────────────────────────────────────────────────────────────
local footLive = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
footLive:SetPoint("TOPLEFT", win, "TOPLEFT", 14, -(68 + LIST_H + 10))
footLive:SetWidth(WIN_W - 28)
footLive:SetJustifyH("LEFT")
footLive:SetText("")

local footHint = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
footHint:SetPoint("TOPLEFT", win, "TOPLEFT", 14, -(68 + LIST_H + 28))
footHint:SetWidth(WIN_W - 28)
footHint:SetJustifyH("LEFT")
footHint:SetText("Drag spells / items / macros onto the list to add.  Drag rows to reorder.  Right-click a row to copy, paste, duplicate or delete.  Conditions on health and rage are checked by the reader.")

-- ── popup menu + prompt ────────────────────────────────────────────────────
local catcher = CreateFrame("Button", "SS2EditorCatcher", UIParent)
catcher:SetAllPoints(UIParent)
catcher:SetFrameStrata("FULLSCREEN_DIALOG")
catcher:Hide()

local popup = CreateFrame("Frame", "SS2EditorPopup", UIParent, "BackdropTemplate")
popup:SetFrameStrata("FULLSCREEN_DIALOG")
popup:SetFrameLevel(100)
backdrop(popup, 0.06, 0.06, 0.08, 0.97)
popup:Hide()
popup:EnableMouse(true)

local popupRows = {}
local function popupRow(i)
	local b = popupRows[i]
	if not b then
		b = CreateFrame("Button", nil, popup)
		b:SetSize(200, 22)
		b.hl = b:CreateTexture(nil, "HIGHLIGHT")
		b.hl:SetAllPoints()
		b.hl:SetColorTexture(1, 1, 1, 0.12)
		b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		b.text:SetPoint("LEFT", b, "LEFT", 10, 0)
		b.text:SetJustifyH("LEFT")
		popupRows[i] = b
	end
	return b
end

function E.ClosePopup()
	E.popupSeq = (E.popupSeq or 0) + 1
	popup:Hide()
	catcher:Hide()
end

-- items: { { text = , onClick = , checked = , title = } , ... }
function E.Popup(anchor, items, width)
	width = width or 240
	for i, it in ipairs(items) do
		local b = popupRow(i)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", popup, "TOPLEFT", 4, -4 - (i - 1) * 22)
		b:SetSize(width - 8, 22)
		if it.title then
			b.text:SetText(it.text)
			b.text:SetTextColor(1, 0.82, 0)
			b:SetScript("OnClick", nil)
			b:EnableMouse(false)
		else
			b.text:SetText((it.checked and "> " or "   ") .. it.text)
			if it.checked then b.text:SetTextColor(0.4, 1, 0.4) else b.text:SetTextColor(1, 1, 1) end
			b:EnableMouse(true)
			b:SetScript("OnClick", function()
				E.ClosePopup()
				if it.onClick then it.onClick() end
			end)
		end
		b:Show()
	end
	for i = #items + 1, #popupRows do popupRows[i]:Hide() end
	popup:SetSize(width, #items * 22 + 8)
	local left, top = anchor:GetLeft() or 200, anchor:GetTop() or 400
	local x, y = left, top - 2
	-- keep on screen
	local s = UIParent:GetEffectiveScale()
	local sw, sh = GetScreenWidth() / s, GetScreenHeight() / s
	if x + width > sw then x = sw - width end
	if y - (#items * 22 + 8) < 0 then y = #items * 22 + 8 end
	popup:ClearAllPoints()
	popup:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y)
	-- show after the click that opened the menu has finished, or the same
	-- mouse-up would land on the menu / the click-catcher and close it again
	E.popupSeq = (E.popupSeq or 0) + 1
	local seq = E.popupSeq
	C_Timer.After(0.03, function()
		if E.popupSeq == seq then
			popup:Show()
			catcher:Show()
		end
	end)
end
catcher:SetScript("OnClick", function() E.ClosePopup() end)

-- small text prompt (new / rename rotation) --------------------------------
local prompt = CreateFrame("Frame", "SS2EditorPrompt", UIParent, "BackdropTemplate")
prompt:SetSize(300, 120)
prompt:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
backdrop(prompt, 0.05, 0.05, 0.07, 0.97)
prompt:SetFrameStrata("FULLSCREEN_DIALOG")
prompt:EnableMouse(true)
prompt:Hide()
local promptTitle = prompt:CreateFontString(nil, "OVERLAY", "GameFontNormal")
promptTitle:SetPoint("TOPLEFT", prompt, "TOPLEFT", 12, -10)
local promptBox = CreateFrame("EditBox", nil, prompt, "InputBoxTemplate")
promptBox:SetSize(260, 22)
promptBox:SetPoint("TOPLEFT", prompt, "TOPLEFT", 18, -42)
promptBox:SetAutoFocus(false)
promptBox:SetFontObject("ChatFontNormal")
promptBox:SetTextInsets(0, 0, 0, 0)
promptBox:SetMaxLetters(40)
local promptOk = CreateFrame("Button", nil, prompt, "UIPanelButtonTemplate")
promptOk:SetSize(80, 22)
promptOk:SetPoint("BOTTOMLEFT", prompt, "BOTTOMLEFT", 12, 10)
promptOk:SetText("OK")
local promptCancel = CreateFrame("Button", nil, prompt, "UIPanelButtonTemplate")
promptCancel:SetSize(80, 22)
promptCancel:SetPoint("BOTTOMLEFT", prompt, "BOTTOMLEFT", 100, 10)
promptCancel:SetText("Cancel")
promptCancel:SetScript("OnClick", function() prompt:Hide() end)

local promptAccept
local function promptDone()
	local text = strtrim(promptBox:GetText() or "")
	prompt:Hide()
	if text ~= "" and promptAccept then promptAccept(text) end
end
promptOk:SetScript("OnClick", promptDone)
promptBox:SetScript("OnEnterPressed", promptDone)
promptBox:SetScript("OnEscapePressed", function() prompt:Hide() end)

function E.Prompt(text, default, onAccept)
	promptTitle:SetText(text)
	promptBox:SetText(default or "")
	promptAccept = onAccept
	prompt:Show()
	promptBox:SetFocus()
	promptBox:HighlightText()
end

-- ── data operations ────────────────────────────────────────────────────────
function E.Move(from, to)
	local entries = R.Entries()
	if not entries[from] or not entries[to] or from == to then return end
	local e = table.remove(entries, from)
	table.insert(entries, to, e)
	R.Changed()
	E.Refresh()
end

-- insert a copy of `src` at position `pos` (1-based; nil = append)
function E.InsertEntry(src, pos)
	local entries = R.Entries()
	if #entries >= R.MAX then
		SS.Msg("rotation is full (" .. R.MAX .. " entries max)")
		return nil
	end
	local e = R.CopyEntry(src)
	if pos then table.insert(entries, pos, e) else entries[#entries + 1] = e end
	R.Changed()
	E.Select(e)
	return e
end

-- Add a brand-new entry for a spell (default conditions: in combat, usable,
-- in range).  Used by the "Add ability" pool menu.
function E.AddSpellEntry(spellID)
	if not spellID then return nil end
	local entries = R.Entries()
	if #entries >= R.MAX then
		SS.Msg("rotation is full (" .. R.MAX .. " entries max)")
		return nil
	end
	local e = R.NewEntry("spell", { spellID = spellID })
	local idx = E.SelectedIndex()
	if idx then table.insert(entries, idx + 1, e) else entries[#entries + 1] = e end
	R.Changed()
	if SS.Streamer and SS.Streamer.WarmCache then SS.Streamer.WarmCache() end
	E.Select(e)
	E.Refresh()
	return e
end

-- The pool: every spell in the addon's spell list (SS.Spells -- the Prot
-- Warrior abilities), sorted by name.  Already-used spells are listed too,
-- marked "(in rotation)": adding one again makes a second entry for the same
-- spell with its own conditions.
function E.AbilityMenu(anchor)
	local inRot = {}
	for _, e in ipairs(R.Entries()) do
		if e.kind == "spell" and e.spellID then inRot[e.spellID] = true end
	end
	local pool = {}
	for _, id in pairs(SS.Spells or {}) do
		local name = R.SpellInfo(id)
		if name then pool[#pool + 1] = { id = id, name = name } end
	end
	table.sort(pool, function(a, b) return a.name < b.name end)
	local items = { { text = "Add ability (pool)", title = true } }
	for _, s in ipairs(pool) do
		items[#items + 1] = {
			text = s.name .. (inRot[s.id] and "  |cff888888(in rotation)|r" or ""),
			onClick = function() E.AddSpellEntry(s.id) end,
		}
	end
	if #pool == 0 then
		items[#items + 1] = { text = "(no spells in the pool)", title = true }
	end
	E.Popup(anchor, items, 250)
end

function E.AddFromCursor(pos)
	local fields = R.FromCursor()
	if not fields then
		local k, a, b, c, d = GetCursorInfo()
		SS.Msg("that is not a spell, item or macro (cursor: " .. tostring(k) .. ", "
			.. tostring(a) .. ", " .. tostring(b) .. ", " .. tostring(c) .. ", "
			.. tostring(d) .. ")")
		return nil
	end
	local e = R.NewEntry(fields.kind, fields)
	local entries = R.Entries()
	if #entries >= R.MAX then
		SS.Msg("rotation is full (" .. R.MAX .. " entries max)")
		return nil
	end
	if pos then table.insert(entries, pos, e) else entries[#entries + 1] = e end
	R.Changed()
	E.Select(e)
	E.Refresh()
	return e
end

-- something was dropped from outside: insert at row `pos` (nil = append)
function E.DropCursor(pos)
	E.AddFromCursor(pos)
end

function E.Select(e)
	E.selected = e
	E.Refresh()
end

function E.SelectedIndex()
	local entries = R.Entries()
	for i, e in ipairs(entries) do
		if e == E.selected then return i end
	end
	return nil
end

function E.CopySelected()
	if not E.selected then return end
	E.clipboard = R.CopyEntry(E.selected)
	SS.Msg("copied '" .. tostring(E.selected.name) .. "' (with its conditions)")
end

function E.PasteBelow()
	if not E.clipboard then
		SS.Msg("nothing copied yet")
		return
	end
	local idx = E.SelectedIndex()
	E.InsertEntry(E.clipboard, idx and (idx + 1) or nil)
	E.Refresh()
end

function E.DuplicateSelected()
	if not E.selected then return end
	local idx = E.SelectedIndex()
	E.InsertEntry(E.selected, idx and (idx + 1) or nil)
	E.Refresh()
end

function E.DeleteSelected()
	local e = E.selected
	if not e then return end
	local entries = R.Entries()
	local idx = nil
	for i, ee in ipairs(entries) do
		if ee == e then
			table.remove(entries, i)
			idx = i
			break
		end
	end
	E.selected = entries[idx or 1] or entries[#entries] or nil
	R.Changed()
	E.Refresh()
end

-- ── drag reorder ───────────────────────────────────────────────────────────
function E.BeginDrag(row)
	E.drag = { from = row.index }
	dragLine:Show()
end

function E.UpdateDrag()
	local d = E.drag
	if not d then return end
	local scale = UIParent:GetEffectiveScale()
	local cx, cy = GetCursorPosition()
	cy = cy / scale
	local entries = R.Entries()
	local ins = #entries
	for i = 1, #entries do
		local row = rows[i]
		if row:IsShown() then
			local top, bottom = row:GetTop(), row:GetBottom()
			if top and bottom then
				if cy > top then
					ins = i - 1
					break
				elseif cy >= bottom then
					ins = (cy > (top + bottom) / 2) and i or (i - 1)
					break
				end
			end
		end
	end
	d.ins = ins
	dragLine:ClearAllPoints()
	dragLine:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -ins * ROW_H)
end

function E.EndDrag()
	local d = E.drag
	E.drag = nil
	dragLine:Hide()
	if not d or not d.ins then return end
	local from = d.from
	local to = d.ins
	if from <= to then to = to - 1 end
	if to == from - 1 or to == from then return end
	local entries = R.Entries()
	local e = table.remove(entries, from)
	table.insert(entries, to + 1, e)
	R.Changed()
	E.Refresh()
end

-- ── condition editing ──────────────────────────────────────────────────────
function E.CommitCondNum(box)
	local e = E.selected
	local cr = box:GetParent()
	local c = cr.cond
	if not e or not c then return end
	local d = R.COND[c.type]
	local n = tonumber(strtrim(box:GetText() or "")) or d.default or 1
	if d.min and n < d.min then n = d.min end
	if d.max and n > d.max then n = d.max end
	n = math.floor(n + 0.5)
	if c.n == n then return end
	c.n = n
	R.Changed()
	E.Refresh()
end

function E.CommitCondSpell(box)
	local e = E.selected
	local cr = box:GetParent()
	local c = cr.cond
	if not e or not c then return end
	local text = strtrim(box:GetText() or "")
	if text == "" then
		if c.spell then
			R.SetCondSpell(c, nil)
			R.Changed()
			E.Refresh()
		end
		return
	end
	local id = tonumber(text)
	if not id then
		local ok, info = pcall(C_Spell.GetSpellInfo, text)
		if ok and type(info) == "table" and type(info.spellID) == "number" then id = info.spellID end
		if not id then
			local ok2, _, _, _, _, _, _, sid = pcall(GetSpellInfo, text)
			if ok2 and type(sid) == "number" then id = sid end
		end
	end
	if not id then
		SS.Msg("spell not found: " .. text)
		E.Refresh()
		return
	end
	if c.spell == id then return end
	R.SetCondSpell(c, id)
	R.Changed()
	E.Refresh()
end

function E.DropCondSpell(box)
	local cr = box:GetParent()
	local c = cr.cond
	if not c then return end
	local f = R.FromCursor()
	if f and f.kind == "spell" then
		R.SetCondSpell(c, f.spellID)
		R.Changed()
		E.Refresh()
	end
end

function E.AddCond(typeId)
	local e = E.selected
	if not e then return end
	e.conds = e.conds or {}
	if #e.conds >= MAX_CONDS then
		SS.Msg("too many conditions (max " .. MAX_CONDS .. ")")
		return
	end
	local d = R.COND[typeId]
	local c = { type = typeId }
	if d.kind == "num" or d.kind == "spellnum" then c.n = d.default end
	e.conds[#e.conds + 1] = c
	R.Changed()
	E.Refresh()
end

function E.CondMenu(anchor)
	if not E.selected then return end
	local items = { { text = "Add a condition:", title = true } }
	for _, d in ipairs(R.CONDS) do
		items[#items + 1] = { text = d.label .. (d.kind == "num" and "  N"
			or (d.kind == "spell" and "  <spell>"
			or (d.kind == "spellnum" and "  <spell>  N" or ""))),
			onClick = function() E.AddCond(d.id) end }
	end
	E.Popup(anchor, items, 280)
end

-- ── entry context menu ─────────────────────────────────────────────────────
function E.EntryMenu(row)
	local e = row.entry
	if not e then return end
	E.Select(e)
	local idx = row.index
	E.Popup(row, {
		{ text = e.name or "?", title = true },
		{ text = "Copy (with conditions)", onClick = function() E.CopySelected() end },
		{ text = "Paste below", onClick = function() E.PasteBelow() end },
		{ text = "Duplicate", onClick = function() E.DuplicateSelected() end },
		{ text = "Delete", onClick = function() E.DeleteSelected() end },
	}, 220)
end

-- ── rotation menu ──────────────────────────────────────────────────────────
function E.SetRotation(i)
	if not SS.db.rotations[i] then return end
	SS.db.active = i
	E.selected = nil
	R.Changed()
	E.Refresh()
end

function E.RotationMenu(anchor)
	local db = SS.db
	local items = { { text = "Rotations:", title = true } }
	for i, rot in ipairs(db.rotations) do
		items[#items + 1] = {
			text = string.format("%s (%d)", rot.name, #rot.entries),
			checked = (i == db.active),
			onClick = function() E.SetRotation(i) end,
		}
	end
	items[#items + 1] = { text = "New rotation…", onClick = function()
		E.Prompt("New rotation name", "Rotation " .. (#db.rotations + 1), function(text)
			db.rotations[#db.rotations + 1] = { name = text, entries = {} }
			E.SetRotation(#db.rotations)
			SS.Msg("created rotation '" .. text .. "' — drag spells onto the list")
		end)
	end }
	items[#items + 1] = { text = "Duplicate current", onClick = function()
		local cur = db.rotations[db.active]
		if not cur then return end
		local copy = { name = cur.name .. " copy", entries = {} }
		for i, e in ipairs(cur.entries) do copy.entries[i] = R.CopyEntry(e) end
		db.rotations[#db.rotations + 1] = copy
		E.SetRotation(#db.rotations)
	end }
	items[#items + 1] = { text = "Rename current…", onClick = function()
		local cur = db.rotations[db.active]
		if not cur then return end
		E.Prompt("Rename rotation", cur.name, function(text)
			cur.name = text
			E.Refresh()
		end)
	end }
	items[#items + 1] = { text = "Delete current", onClick = function()
		if #db.rotations <= 1 then
			SS.Msg("cannot delete the only rotation")
			return
		end
		table.remove(db.rotations, db.active)
		if db.active > #db.rotations then db.active = #db.rotations end
		E.selected = nil
		R.Changed()
		E.Refresh()
	end }
	E.Popup(anchor, items, 260)
end

-- ── refresh ────────────────────────────────────────────────────────────────
local updating = false

local function keyInfo(i)
	local key = SS.Bridge.KeyFor(i)
	local r = SS.Bridge.read and SS.Bridge.read[i]
	local src = r and r.src or nil
	local srcTxt = ""
	if src == "auto" then srcTxt = "auto-bound"
	elseif src == "fixed" then srcTxt = "fixed"
	elseif src == "bar" then srcTxt = "from action bar"
	elseif src == "spell" then srcTxt = "SPELL binding"
	elseif src == "item" then srcTxt = "ITEM binding"
	elseif src == "macro" then srcTxt = "MACRO binding" end
	return key, srcTxt
end

function E.RefreshRows()
	local rot = R.Active()
	rotBtn:SetText("Rotation: " .. (rot and rot.name or "?"))
	enabledCb:SetChecked(SS.enabled and true or false)
	local entries = rot and rot.entries or {}
	for i = 1, R.MAX do
		local row = rows[i]
		local e = entries[i]
		if e then
			row:Show()
			row.index = i
			row.entry = e
			row.cb:SetChecked(e.enabled ~= false)
			row.icon:SetTexture(e.icon or DEFAULT_ICON)
			row.name:SetText(clip(string.format("%d.  %s", i, e.name or "?"), 28))
			local key, srcTxt = keyInfo(i)
			local sub = string.format("[%s]%s  %s", tostring(key or "-"),
				srcTxt ~= "" and (" " .. srcTxt) or "", R.CondSummary(e))
			row.sub:SetText(clip(sub, 42))
			row.sel:SetShown(e == E.selected)
			row.up:SetShown(i > 1)
			row.down:SetShown(i < #entries)
		else
			row:Hide()
			row.entry = nil
			row.index = nil
		end
	end
	emptyText:SetShown(#entries == 0)
	scrollChild:SetHeight(math.max(1, #entries * ROW_H))
	local maxScroll = math.max(0, #entries * ROW_H - LIST_H)
	if scroll:GetVerticalScroll() > maxScroll then scroll:SetVerticalScroll(maxScroll) end
end

function E.RefreshDetail()
	local e = E.selected
	local entries = R.Entries()
	if e then
		local found = false
		for _, ee in ipairs(entries) do if ee == e then found = true break end end
		if not found then e = entries[1]; E.selected = e end
	end
	if not e then
		dIcon:Hide()
		dName:SetText("")
		dKind:SetText("")
		dKey:SetText("")
		dEnabled:Hide()
		rebindBtn:Hide()
		condHeader:Hide()
		addCondBtn:Hide()
		copyBtn:Hide()
		pasteBtn:Hide()
		delBtn:Hide()
		dHint:Show()
		for i = 1, MAX_CONDS do condRows[i]:Hide(); condRows[i].cond = nil end
		return
	end
	dHint:Hide()
	dIcon:SetTexture(e.icon or DEFAULT_ICON)
	dIcon:Show()
	dName:SetText(e.name or "?")
	dKind:SetText(R.KindLabel(e))
	local key, srcTxt = keyInfo(E.SelectedIndex())
	dKey:SetText("Key: |cffffff00" .. tostring(key or "-") .. "|r" .. (srcTxt ~= "" and ("  (" .. srcTxt .. ")") or ""))
	dEnabled:Show()
	dEnabled:SetChecked(e.enabled ~= false)
	rebindBtn:Show()
	condHeader:Show()
	addCondBtn:Show()
	copyBtn:Show()
	pasteBtn:Show()
	delBtn:Show()

	local conds = e.conds or {}
	for i = 1, MAX_CONDS do
		local cr = condRows[i]
		local c = conds[i]
		cr.cond = c
		if c then
			local d = R.COND[c.type]
			cr:Show()
			cr.label:SetText(d and d.label or c.type)
			local kind = d and d.kind or ""
			if kind == "num" or kind == "spellnum" then
				cr.numBox:Show()
				cr.numSuffix:Show()
				cr.numSuffix:SetText(d.suffix or "")
				if not cr.numBox:HasFocus() then
					cr.numBox:SetText(tostring(c.n or d.default or ""))
				end
			else
				cr.numBox:Hide()
				cr.numSuffix:Hide()
			end
			if kind == "spell" or kind == "spellnum" then
				cr.spellBox:Show()
				cr.spellIcon:Show()
				local icon
				if c.spell then
					if not c.spellName then c.spellName = R.SpellInfo(c.spell) end
					icon = select(2, R.SpellInfo(c.spell))
				end
				cr.spellIcon:SetTexture(icon or DEFAULT_ICON)
				if not cr.spellBox:HasFocus() then
					cr.spellBox:SetText(c.spellName or (c.spell and tostring(c.spell)) or "")
				end
			else
				cr.spellBox:Hide()
				cr.spellIcon:Hide()
			end
			if kind == "spellnum" then
				-- [spell 104][icon][N 44][s] -- both a spell and a number
				cr.spellBox:ClearAllPoints()
				cr.spellBox:SetPoint("LEFT", cr, "LEFT", 126, 0)
				cr.spellBox:SetWidth(104)
				cr.spellIcon:ClearAllPoints()
				cr.spellIcon:SetPoint("LEFT", cr, "LEFT", 234, 0)
				cr.numBox:ClearAllPoints()
				cr.numBox:SetPoint("LEFT", cr, "LEFT", 260, 0)
				cr.numBox:SetWidth(44)
				cr.numSuffix:ClearAllPoints()
				cr.numSuffix:SetPoint("LEFT", cr, "LEFT", 308, 0)
			else
				cr.spellBox:ClearAllPoints()
				cr.spellBox:SetPoint("LEFT", cr, "LEFT", 126, 0)
				cr.spellBox:SetWidth(150)
				cr.spellIcon:ClearAllPoints()
				cr.spellIcon:SetPoint("LEFT", cr, "LEFT", 280, 0)
				cr.numBox:ClearAllPoints()
				cr.numBox:SetPoint("LEFT", cr, "LEFT", 126, 0)
				cr.numBox:SetWidth(48)
				cr.numSuffix:ClearAllPoints()
				cr.numSuffix:SetPoint("LEFT", cr, "LEFT", 180, 0)
			end
		else
			cr:Hide()
			cr.cond = nil
		end
	end
end

function E.Refresh()
	if updating then return end
	updating = true
	E.RefreshRows()
	E.RefreshDetail()
	E.UpdateLive()
	updating = false
end

-- first entry the reader would press right now: mask bit set and not on cooldown
function E.NextReady()
	local vals = SS.Beacon and SS.Beacon.values or {}
	local mask = vals.mask or 0
	local cdActive = SS.Beacon and SS.Beacon.cdActive or {}
	for i = 1, R.MAX do
		if math.floor(mask / 2 ^ (i - 1)) % 2 == 1 and cdActive[i] ~= true then
			return i
		end
	end
	return 0
end

function E.UpdateLive()
	local cur = E.NextReady()
	for i = 1, R.MAX do
		local row = rows[i]
		if row.entry then row.live:SetShown(i == cur) end
	end
	local trig = cur > 0 and SS.Triggers[cur] or nil
	if trig and SS.enabled then
		local key = SS.Bridge.KeyFor(cur)
		footLive:SetText("|cff40ff40Reader next presses:|r  " .. tostring(key or "?") .. "  " .. tostring(trig.Name))
	elseif not SS.enabled then
		footLive:SetText("|cffff5555Rotation is OFF|r (toggle with ` in game)")
	else
		footLive:SetText("|cff888888Nothing ready right now|r")
	end
end

-- live tick: row highlight + drag tracking
local acc = 0
win:SetScript("OnUpdate", function(self, elapsed)
	if not self:IsShown() then return end
	if E.drag then
		E.UpdateDrag()
		if not IsMouseButtonDown("LeftButton") then E.EndDrag() end
		return
	end
	acc = acc + elapsed
	if acc < 0.1 then return end
	acc = 0
	E.UpdateLive()
end)

-- ── show / hide ────────────────────────────────────────────────────────────
function E.Show()
	if SS.db and SS.db.editorPos then
		local p = SS.db.editorPos
		win:ClearAllPoints()
		win:SetPoint(p.point or "CENTER", UIParent, p.relPoint or "CENTER", p.x or 0, p.y or 0)
	end
	win:Show()
	E.Refresh()
end

function E.Hide()
	win:Hide()
	E.ClosePopup()
end

function E.Toggle()
	if win:IsShown() then E.Hide() else E.Show() end
end

function SS.ShowEditor()
	E.Toggle()
end

SS.RebuildUI = function() if win:IsShown() then E.Refresh() end end
