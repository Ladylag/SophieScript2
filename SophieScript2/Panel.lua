-- SophieScript2 / Panel.lua
--
-- Always-on status panel: what the addon knows, what the reader is about to
-- press, and why the rest are not ready.  Draggable; position is remembered.
-- Toggle with the key binding (Key Bindings -> AddOns -> SophieScript2),
-- /ss panel, or the backtick binding for on/off.

local SS = _G.SophieScript2

local P = {}
SS.Panel = P

local WIDTH = 320
local LINE_H = 14
local MAX_LINES = 8

-- The secret-number conditions (health %, rage) of an entry are applied by
-- the external reader on top of the addon's plain conditions.  Here they are
-- only shown as a note next to the entry.
local function readerNote(entry)
	if not entry then return "" end
	local R = SS.Rotation
	local p = R and R.ReaderParams(entry)
	if not p then return "" end
	local parts = {}
	if p.hpBelow > 0 then parts[#parts + 1] = string.format("hp < %d%%", p.hpBelow) end
	if p.hpAbove > 0 then parts[#parts + 1] = string.format("hp > %d%%", p.hpAbove) end
	if p.rageAtLeast > 0 then parts[#parts + 1] = string.format("rage >= %d", p.rageAtLeast) end
	if p.rageBelow > 0 then parts[#parts + 1] = string.format("rage < %d", p.rageBelow) end
	return table.concat(parts, ", ")
end

local frame = CreateFrame("Frame", "SophieScript2Panel", UIParent, "BackdropTemplate")
frame:SetSize(WIDTH, 120)
frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40, -120)
frame:SetBackdrop({ bgFile = "Interface\\Tooltip\\UI-Tooltip-Background",
	edgeFile = "Interface\\Tooltip\\UI-Tooltip-Border", tile = true, tileSize = 16, edgeSize = 12,
	insets = { left = 2, right = 2, top = 2, bottom = 2 } })
frame:SetBackdropColor(0.04, 0.04, 0.06, 0.80)
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", function(self)
	self:StopMovingOrSizing()
	if SS.db then
		local point, _, relPoint, x, y = self:GetPoint()
		SS.db.panelPos = { point = point, relPoint = relPoint, x = x, y = y }
	end
end)
frame:SetFrameStrata("MEDIUM")

local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
title:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -8)
title:SetText("SophieScript2")

local state = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
state:SetPoint("TOPLEFT", title, "TOPLEFT", 110, 0)
state:SetText("")

local info = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
info:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -24)
info:SetWidth(WIDTH - 20)
info:SetJustifyH("LEFT")
info:SetText("")

local nextline = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
nextline:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -40)
nextline:SetWidth(WIDTH - 20)
nextline:SetJustifyH("LEFT")
nextline:SetText("")

-- reader liveness: the addon cannot see the reader's beacon scan, but every
-- successful player cast is proof the reader's keys are landing
local readerline = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
readerline:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -54)
readerline:SetWidth(WIDTH - 20)
readerline:SetJustifyH("LEFT")
readerline:SetText("")

local ROWS_TOP = 72

local rows = {}
for i = 1, MAX_LINES do
	local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -ROWS_TOP - (i - 1) * LINE_H)
	fs:SetWidth(WIDTH - 24)
	fs:SetJustifyH("LEFT")
	fs:SetText("")
	rows[i] = fs
end

local foot = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
foot:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -ROWS_TOP - MAX_LINES * LINE_H - 2)
foot:SetWidth(WIDTH - 20)
foot:SetJustifyH("LEFT")
foot:SetText("` = on/off   ·   /ss panel = hide")

local function secretOk(trig, enemies)
	local note = readerNote(trig.Entry)
	if note == "" then return true, "" end
	-- the addon cannot read health / rage in combat: the reader decides
	return nil, note
end

function P:Refresh()
	local vals = SS.Beacon and SS.Beacon.values or {}
	local enemies = vals.enemyCount or 0
	local inCombat = vals.inCombat == 1
	local hasTarget = vals.targetExists == 1
	local tname = ""
	if hasTarget then
		local ok, n = pcall(UnitName, "target")
		if ok and type(n) == "string" then tname = n end
	end

	if SS.enabled then
		state:SetText("|cff40ff40ON|r")
	else
		state:SetText("|cffff5555OFF|r")
	end

	local parts = {}
	parts[#parts + 1] = inCombat and "|cffffa040in combat|r" or "out of combat"
	parts[#parts + 1] = hasTarget and ("target: " .. tname) or "no target"
	parts[#parts + 1] = string.format("enemies: %d", enemies)
	if (vals.petCount or 0) > 0 then
		parts[#parts + 1] = string.format("in melee: %d", vals.petCount)
	end
	if vals.chatActive == 1 then
		parts[#parts + 1] = "|cffffd100typing (reader holds keys)|r"
	end
	info:SetText(table.concat(parts, "   "))

	local mask = vals.mask or 0
	local cdActive = SS.Beacon and SS.Beacon.cdActive or {}
	local shown, firstKey, firstNote = 0, nil, nil
	for i, trig in ipairs(SS.Triggers) do
		if mask >= 2 ^ (i - 1) and math.floor(mask / 2 ^ (i - 1)) % 2 == 1 then
			local okExtra, note = secretOk(trig, enemies)
			local onCd = cdActive[i] == true
			if okExtra ~= false and shown < MAX_LINES then
				shown = shown + 1
				local key = SS.Bridge.KeyFor(i) or "?"
				local fs = rows[shown]
				if not firstKey and not onCd then
					firstKey = key
					firstNote = note
				end
				local tag
				if onCd then
					tag = "|cff888888on cooldown|r"
				elseif okExtra == nil then
					tag = "|cffaaaaaa(" .. note .. ")|r"
				else
					tag = "|cff40ff40READY|r"
				end
				fs:SetText(string.format("%s  %-18s  %-9s  %s",
					(not onCd and firstKey == key) and "|cffffff00>|r" or " ",
					trig.Name, key, tag))
			end
		end
	end
	for i = shown + 1, MAX_LINES do rows[i]:SetText("") end

	if not SS.enabled then
		nextline:SetText("|cff888888reader idle (rotation off)|r")
	elseif firstKey then
		nextline:SetText("|cffffff00next press:|r " .. firstKey
			.. (firstNote ~= "" and ("  |cffaaaaaa" .. firstNote .. "|r") or ""))
	else
		nextline:SetText("|cff888888nothing ready|r")
	end

	-- reader liveness from the addon's own cast events
	local now = GetTime()
	local since = SS.LastCast and (now - SS.LastCast) or nil
	if not SS.enabled then
		readerline:SetText("")
	elseif since == nil then
		readerline:SetText("|cff888888reader: no cast seen yet|r")
	elseif since < 3 then
		readerline:SetText(string.format("|cff40ff40reader: pressing (last cast %.1fs ago)|r", since))
	else
		readerline:SetText(string.format("|cffaaaaaareader: no cast for %.0fs|r", since))
	end

	local h = ROWS_TOP + MAX_LINES * LINE_H + 18
	frame:SetHeight(h)
	foot:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -(ROWS_TOP + MAX_LINES * LINE_H))
end

local acc = 0
frame:SetScript("OnUpdate", function(self, elapsed)
	acc = acc + elapsed
	if acc < 0.1 then return end
	acc = 0
	P:Refresh()
end)

function P:Show()
	frame:Show()
	self:Refresh()
end

function P:Hide()
	frame:Hide()
end

function SS.TogglePanel()
	if frame:IsShown() then
		P:Hide()
		if SS.db then SS.db.showPanel = false end
	else
		P:Show()
		if SS.db then SS.db.showPanel = true end
	end
end

function P:Init()
	if SS.db and SS.db.panelPos then
		local p = SS.db.panelPos
		frame:ClearAllPoints()
		frame:SetPoint(p.point or "TOPLEFT", UIParent, p.relPoint or "TOPLEFT", p.x or 40, p.y or -120)
	end
	if not SS.db or SS.db.showPanel ~= false then
		P:Show()
	else
		frame:Hide()
	end
end
