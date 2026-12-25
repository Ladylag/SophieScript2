-- SophieScript2 / UI.lua
-- A small window that lists the triggers in priority order, highlights the
-- one currently being sent to the watcher, and lets each be enabled/disabled
-- with a click. Toggle with /ss ui.

local SS = _G.SophieScript2

local ui = CreateFrame("Frame", "SophieScript2Frame", UIParent, "BackdropTemplate")
ui:SetSize(320, 520)
ui:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
ui:SetBackdrop({ bgFile = "Interface\\Tooltip\\UI-Tooltip-Background",
	edgeFile = "Interface\\Tooltip\\UI-Tooltip-Border", tile = true, tileSize = 16, edgeSize = 12,
	insets = { left = 2, right = 2, top = 2, bottom = 2 } })
ui:SetBackdropColor(0.05, 0.05, 0.05, 0.92)
ui:SetMovable(true)
ui:EnableMouse(true)
ui:RegisterForDrag("LeftButton")
ui:SetScript("OnDragStart", ui.StartMoving)
ui:SetScript("OnDragStop", ui.StopMovingOrSizing)
ui:Hide()

local title = ui:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("TOPLEFT", ui, "TOPLEFT", 12, -10)
title:SetText("SophieScript2 — Prot Warrior")

local close = CreateFrame("Button", nil, ui, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", ui, "TOPRIGHT", 2, 2)
close:SetScript("OnClick", function() ui:Hide() end)

local master = CreateFrame("CheckButton", nil, ui, "UICheckButtonTemplate")
master:SetPoint("TOPLEFT", ui, "TOPLEFT", 10, -32)
master.text = master:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
master.text:SetPoint("LEFT", master, "RIGHT", 2, 0)
master.text:SetText("Enabled")
master:SetScript("OnClick", function(self)
	SS.enabled = self:GetChecked() and true or false
	if SS.db then SS.db.enabled = SS.enabled end
	if not SS.enabled then SS.Bridge:SetIndex(0) end
end)

local rows = {}
local ROW_H = 22

local function makeRow(i, trig)
	local row = CreateFrame("Button", nil, ui)
	row:SetPoint("TOPLEFT", ui, "TOPLEFT", 10, -60 - (i - 1) * ROW_H)
	row:SetSize(300, ROW_H)
	local hl = row:CreateTexture(nil, "BACKGROUND")
	hl:SetAllPoints()
	hl:SetColorTexture(0.2, 0.6, 0.2, 0.35)
	hl:Hide()
	row.hl = hl

	local cb = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
	cb:SetSize(18, 18)
	cb:SetPoint("LEFT", row, "LEFT", 0, 0)
	cb:SetScript("OnClick", function(self)
		SS.db.disabled = SS.db.disabled or {}
		SS.db.disabled[i] = (not self:GetChecked()) or nil
	end)
	row.cb = cb

	local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("LEFT", row, "LEFT", 24, 0)
	fs:SetWidth(200)
	fs:SetJustifyH("LEFT")
	fs:SetText(string.format("%2d  %s", i, trig.Name))
	row.fs = fs

	local key = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	key:SetPoint("RIGHT", row, "RIGHT", -4, 0)
	key:SetJustifyH("RIGHT")
	key:SetText(SS.Bridge.KeyFor(i) or "")
	rows[i] = row
end

local lastIndex = -1
local acc = 0
ui:SetScript("OnUpdate", function(self, elapsed)
	acc = acc + elapsed
	if acc < 0.1 then return end
	acc = 0
	master:SetChecked(SS.enabled)
	local cur = SS.Bridge.index
	if cur ~= lastIndex then
		for i, row in ipairs(rows) do row.hl:SetShown(i == cur) end
		lastIndex = cur
	end
	for i, row in ipairs(rows) do
		row.cb:SetChecked(not (SS.db.disabled and SS.db.disabled[i]))
	end
end)

function SS.ShowUI()
	if not ui.rowsBuilt then
		for i, trig in ipairs(SS.Triggers) do makeRow(i, trig) end
		ui.rowsBuilt = true
	end
	ui:SetShown(not ui:IsShown())
end

-- Rebuild row text if the trigger list changed (future: spec switch).
function SS.RebuildUI()
	for i, row in ipairs(rows) do
		row.fs:SetText(string.format("%2d  %s", i, SS.Triggers[i] and SS.Triggers[i].Name or ""))
		row.key:SetText(SS.Bridge.KeyFor(i) or "")
	end
end

local orig = SS.HandleSlash
SS.HandleSlash = function(input)
	local cmd = (input or ""):match("^%s*(%S*)")
	if cmd and cmd:lower() == "ui" then
		SS.ShowUI()
	else
		orig(input)
	end
end
