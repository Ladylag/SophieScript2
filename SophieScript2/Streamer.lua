-- SophieScript2 / Streamer.lua
--
-- The "streamer" window (the Details! Streamer plugin's job): a small,
-- movable, lockable frame that shows
--   * the current GCD and the ability that started it (icon + name + bar), and
--   * the last 5 CONFIRMED actions -- casts the game itself reported as done
--     via UNIT_SPELLCAST_SUCCEEDED for the player.  Key presses that were
--     swallowed (out of range, on cooldown, no target) never appear here.
--
-- Movable by dragging the title bar; right-click the frame (or click the
-- lock label, or /ss streamer lock) to lock / unlock it.  /ss streamer shows
-- or hides it; /ss streamer reset puts it back in the middle.
--
-- Off-GCD abilities (Shield Block, Ignore Pain, Avatar, ...) do not start a
-- GCD, so they must not show a 1.5 s bar: the row fills instantly.  Known
-- off-GCD spells are listed in OFF_GCD_SEED; any other one is learned the
-- first time a cast arrives while the GCD is still running from it (a cast
-- landing well inside a running GCD proves the cast that started that GCD
-- was off-GCD), and the learned list is saved in SS.db.streamer.offGcd.
--
-- Secret-safe: in 12.x combat a cast event's spellID can be a secret value.
-- When it is, we match it against the rotation's spell IDs inside pcall (a
-- comparison against a secret yields a secret boolean, which is only usable
-- in a branch if the API allows it), and failing that fall back to the entry
-- the addon believes the reader pressed (first eligible, off cooldown).

local SS = _G.SophieScript2
local R = SS.Rotation

local S = {}
SS.Streamer = S

-- layout (kept ~25% smaller than the first version) ------------------------
local WIDTH = 192
local HEADER_H = 15
local GCD_H = 21
local ROW_H = 18
local MAX_HISTORY = 5
local GCD_BASE = 1.5
local DEFAULT_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local NAME_CHARS = 22

local isSecret = issecretvalue or function() return false end

-- state ---------------------------------------------------------------------
local history = {}          -- newest first: { t, spellID, name, icon, offGcd }
local gcdStart, gcdEnd, gcdDur = 0, 0, 0
local gcdItem = nil         -- the cast that started the running GCD
local infoCache = {}        -- spellID -> { name, icon }

-- Prot Warrior abilities that are off the GCD (they never start a GCD).
-- Wrong guesses are harmless: the learning rule below corrects them.
local OFF_GCD_SEED = {
	[2565] = true,    -- Shield Block
	[190456] = true,  -- Ignore Pain
	[107574] = true,  -- Avatar
	[1160] = true,    -- Demoralizing Shout
	[871] = true,     -- Shield Wall
	[12975] = true,   -- Last Stand
	[97462] = true,   -- Rallying Cry
	[1161] = true,    -- Challenging Shout
	[23920] = true,   -- Spell Reflection
}
local offGcd = {}

local function loadOffGcd()
	offGcd = {}
	for id in pairs(OFF_GCD_SEED) do offGcd[id] = true end
	local saved = SS.db and SS.db.streamer and SS.db.streamer.offGcd
	if type(saved) == "table" then
		for id, v in pairs(saved) do
			if v and type(id) == "number" then offGcd[id] = true end
		end
	end
end

local function saveOffGcd()
	SS.db = SS.db or {}
	SS.db.streamer = SS.db.streamer or {}
	local out = {}
	for id, v in pairs(offGcd) do
		if v and not OFF_GCD_SEED[id] then out[id] = true end
	end
	SS.db.streamer.offGcd = out
end

-- helpers -------------------------------------------------------------------

local function clip(s, chars)
	s = tostring(s or "")
	if #s <= chars then return s end
	return s:sub(1, chars - 3) .. "..."
end

local function setFont(fs, size)
	local ok, path = pcall(fs.GetFont, fs)
	if ok and path then pcall(fs.SetFont, fs, path, size, "") end
end

local function infoFor(spellID)
	if not spellID then return nil, nil end
	local c = infoCache[spellID]
	if c then return c.name, c.icon end
	local name, icon = R.SpellInfo(spellID)
	if name or icon then
		infoCache[spellID] = { name = name, icon = icon }
	end
	return name, icon
end

-- GCD length: 1.5 s base, shortened by haste (melee classes).  GetHaste is a
-- plain number.
local function gcdLength()
	local haste = 0
	local ok, h = pcall(GetHaste)
	if ok and type(h) == "number" and not isSecret(h) then haste = h end
	local d = GCD_BASE / (1 + haste / 100)
	if d < 0.75 then d = 0.75 end
	if d > GCD_BASE then d = GCD_BASE end
	return d
end

-- The addon's own guess at what the reader just pressed: the first entry in
-- the beacon mask that is not on cooldown.
local function guessSpellID()
	local vals = SS.Beacon and SS.Beacon.values or {}
	local mask = vals.mask or 0
	local cdActive = SS.Beacon and SS.Beacon.cdActive or {}
	for i, trig in ipairs(SS.Triggers or {}) do
		local bit = math.floor(mask / 2 ^ (i - 1)) % 2
		if bit == 1 and cdActive[i] ~= true then
			local e = trig.Entry
			if e then
				if e.kind == "spell" then return e.spellID end
				if e.kind == "macro" then return R.MacroSpellID(e.macro) end
			end
		end
	end
	return nil
end

-- Try to identify a secret spellID by comparing it with the rotation's spell
-- IDs.  Any error (secret used in a branch) just means "no match".
local function matchSecret(spellID)
	for _, trig in ipairs(SS.Triggers or {}) do
		local e = trig.Entry
		local sid
		if e then
			if e.kind == "spell" then sid = e.spellID
			elseif e.kind == "macro" then sid = R.MacroSpellID(e.macro) end
		end
		if sid then
			local ok, is = pcall(function()
				if spellID == sid then return true end
				return false
			end)
			if ok and is == true then return sid end
		end
	end
	return nil
end

local function addCast(spellID)
	local now = GetTime()
	local sid
	if spellID ~= nil and not isSecret(spellID) then
		sid = spellID
	else
		sid = matchSecret(spellID) or guessSpellID()
	end
	local name, icon = infoFor(sid)
	if not name then name = sid and ("Spell #" .. tostring(sid)) or "Cast" end
	if not icon then icon = DEFAULT_ICON end

	-- ignore a duplicate report of the same cast
	local prev = history[1]
	if prev and prev.spellID == sid and (now - prev.t) < 0.05 then return end

	local item = { t = now, spellID = sid, name = name, icon = icon }

	-- A cast that lands well inside the running GCD proves that the cast
	-- which started that GCD was off-GCD: learn it, then restart the GCD on
	-- this cast.
	if gcdItem and now < gcdEnd and (gcdEnd - now) > 0.2
		and gcdItem.spellID and gcdItem.spellID ~= sid
		and not offGcd[gcdItem.spellID] then
		offGcd[gcdItem.spellID] = true
		gcdItem.offGcd = true
		saveOffGcd()
	end

	if offGcd[sid] then
		item.offGcd = true
		-- off the GCD: it neither starts nor restarts the GCD
	else
		gcdStart, gcdDur = now, gcdLength()
		gcdEnd = gcdStart + gcdDur
		gcdItem = item
	end

	table.insert(history, 1, item)
	-- one more than the rows shown: the newest cast lives in the GCD row, so
	-- the history keeps MAX_HISTORY casts to show below it
	while #history > MAX_HISTORY + 1 do table.remove(history) end
	S.Refresh()
end

-- frame ---------------------------------------------------------------------

local frame = CreateFrame("Frame", "SophieScript2Streamer", UIParent, "BackdropTemplate")
frame:SetSize(WIDTH, 138)
frame:SetPoint("CENTER", UIParent, "CENTER", -420, 120)
frame:SetBackdrop({
	bgFile = "Interface\\Tooltip\\UI-Tooltip-Background",
	edgeFile = "Interface\\Tooltip\\UI-Tooltip-Border",
	tile = true, tileSize = 16, edgeSize = 10,
	insets = { left = 2, right = 2, top = 2, bottom = 2 },
})
frame:SetBackdropColor(0.04, 0.04, 0.06, 0.82)
frame:SetFrameStrata("MEDIUM")
frame:EnableMouse(true)
frame:SetMovable(true)
frame:RegisterForDrag("LeftButton")

local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
title:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -4)
title:SetText("|cffe6c070Casts|r")
setFont(title, 10)

-- lock label: click to lock / unlock (same as right-clicking the frame)
local lockBtn = CreateFrame("Button", nil, frame)
lockBtn:SetSize(40, 12)
lockBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -4)
lockBtn.label = lockBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
lockBtn.label:SetAllPoints(lockBtn)
lockBtn.label:SetJustifyH("RIGHT")
setFont(lockBtn.label, 9)
lockBtn:SetScript("OnClick", function() S.ToggleLock() end)
lockBtn:SetScript("OnEnter", function(self)
	self.label:SetTextColor(1, 1, 1)
	GameTooltip:SetOwner(self, "ANCHOR_TOP")
	GameTooltip:AddLine("Casts")
	GameTooltip:AddLine("Left-drag the title bar to move.", 1, 1, 1)
	GameTooltip:AddLine("Click here or right-click the frame to lock / unlock.", 1, 1, 1)
	GameTooltip:AddLine("/ss streamer  show / hide", 0.7, 0.7, 0.7)
	GameTooltip:AddLine("/ss streamer reset  recentre", 0.7, 0.7, 0.7)
	GameTooltip:Show()
end)
lockBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- ── GCD row ───────────────────────────────────────────────────────────────
local gcdTop = -HEADER_H - 2
local gcdBarBg = frame:CreateTexture(nil, "ARTWORK")
gcdBarBg:SetColorTexture(0.10, 0.10, 0.13, 0.92)
gcdBarBg:SetPoint("TOPLEFT", frame, "TOPLEFT", 5, gcdTop)
gcdBarBg:SetSize(WIDTH - 10, GCD_H)

local gcdBar = frame:CreateTexture(nil, "OVERLAY")
gcdBar:SetColorTexture(0.25, 0.75, 0.35, 0.45)
gcdBar:SetPoint("TOPLEFT", gcdBarBg, "TOPLEFT", 0, 0)
gcdBar:SetPoint("BOTTOMLEFT", gcdBarBg, "BOTTOMLEFT", 0, 0)
gcdBar:SetWidth(0)

local gcdIcon = frame:CreateTexture(nil, "ARTWORK")
gcdIcon:SetSize(18, 18)
gcdIcon:SetPoint("LEFT", gcdBarBg, "LEFT", 2, 0)
gcdIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
gcdIcon:SetTexture(DEFAULT_ICON)

local gcdName = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
gcdName:SetPoint("LEFT", gcdBarBg, "LEFT", 23, 0)
gcdName:SetWidth(WIDTH - 10 - 23 - 34)
gcdName:SetJustifyH("LEFT")
gcdName:SetText("no casts yet")
setFont(gcdName, 9)

local gcdTime = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
gcdTime:SetPoint("RIGHT", gcdBarBg, "RIGHT", -4, 0)
gcdTime:SetJustifyH("RIGHT")
gcdTime:SetText("")
setFont(gcdTime, 9)

-- ── history rows ──────────────────────────────────────────────────────────
local HIST_TOP = HEADER_H + 2 + GCD_H + 4
local rows = {}
for i = 1, MAX_HISTORY do
	local y = HIST_TOP + (i - 1) * ROW_H
	local row = {}
	row.bg = frame:CreateTexture(nil, "BACKGROUND")
	row.bg:SetPoint("TOPLEFT", frame, "TOPLEFT", 5, -y)
	row.bg:SetSize(WIDTH - 10, ROW_H - 2)
	row.bg:SetColorTexture(0.12, 0.12, 0.15, 0.55)

	row.icon = frame:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(15, 15)
	row.icon:SetPoint("LEFT", frame, "TOPLEFT", 8, -(y + (ROW_H - 2) / 2))
	row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	row.icon:SetTexture(DEFAULT_ICON)
	row.icon:Hide()

	row.name = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.name:SetPoint("LEFT", frame, "TOPLEFT", 27, -(y + (ROW_H - 2) / 2))
	row.name:SetWidth(WIDTH - 27 - 8)
	row.name:SetJustifyH("LEFT")
	row.name:SetText("")
	setFont(row.name, 9)

	rows[i] = row
end

local FOOT_Y = HIST_TOP + MAX_HISTORY * ROW_H + 2
frame:SetHeight(FOOT_Y + 5)

-- ── lock / position ───────────────────────────────────────────────────────
local function streamerDB()
	SS.db = SS.db or {}
	SS.db.streamer = SS.db.streamer or {}
	return SS.db.streamer
end

function S.IsLocked()
	return SS.db and SS.db.streamer and SS.db.streamer.locked == true
end

function S.ToggleLock()
	local db = streamerDB()
	db.locked = not db.locked
	if not db.locked then
		frame:RegisterForDrag("LeftButton")
	else
		frame:RegisterForDrag()
	end
	SS.Msg("streamer " .. (db.locked and "|cffff5555locked|r" or "|cff40ff40unlocked|r"))
	S.Refresh()
	return db.locked
end

frame:SetScript("OnDragStart", function(self)
	if S.IsLocked() then return end
	self:StartMoving()
end)
frame:SetScript("OnDragStop", function(self)
	self:StopMovingOrSizing()
	if SS.db then
		local point, _, relPoint, x, y = self:GetPoint()
		streamerDB().pos = { point = point, relPoint = relPoint, x = x, y = y }
	end
end)
frame:SetScript("OnMouseUp", function(self, button)
	if button == "RightButton" then S.ToggleLock() end
end)

function S.ResetPos()
	streamerDB().pos = nil
	frame:ClearAllPoints()
	frame:SetPoint("CENTER", UIParent, "CENTER", -420, 120)
end

-- ── refresh ───────────────────────────────────────────────────────────────
function S.Refresh()
	local now = GetTime()
	if S.IsLocked() then
		lockBtn.label:SetText("|cff888888locked|r")
	else
		lockBtn.label:SetText("|cffffff00unlock|r")
	end

	local barW = WIDTH - 10
	local last = history[1]

	-- GCD row: while a GCD is running show the ability that started it with
	-- the bar draining; otherwise show the last cast -- full bar ("filled
	-- instantly") when it was off the GCD, empty bar when its GCD has ended.
	if gcdItem and now < gcdEnd then
		local rem = gcdEnd - now
		local frac = gcdDur > 0 and (rem / gcdDur) or 0
		if frac < 0 then frac = 0 elseif frac > 1 then frac = 1 end
		gcdIcon:SetTexture(gcdItem.icon or DEFAULT_ICON)
		gcdIcon:SetVertexColor(1, 1, 1)
		gcdName:SetText(clip(gcdItem.name, NAME_CHARS))
		gcdName:SetTextColor(1, 1, 1)
		gcdTime:SetText(string.format("|cff40ff40%.1fs|r", rem))
		gcdBar:SetWidth(math.max(1, barW * frac))
		if rem < 0.35 then
			gcdBar:SetColorTexture(0.85, 0.55, 0.20, 0.45)
		else
			gcdBar:SetColorTexture(0.25, 0.75, 0.35, 0.45)
		end
	elseif last then
		gcdIcon:SetTexture(last.icon or DEFAULT_ICON)
		gcdIcon:SetVertexColor(0.45, 0.45, 0.45)
		gcdName:SetText("|cff888888" .. clip(last.name, NAME_CHARS) .. "|r")
		gcdName:SetTextColor(0.6, 0.6, 0.6)
		gcdTime:SetText("|cff666666ready|r")
		if last.offGcd then
			gcdBar:SetWidth(barW)
			gcdBar:SetColorTexture(0.25, 0.75, 0.35, 0.22)
		else
			gcdBar:SetWidth(1)
			gcdBar:SetColorTexture(0.25, 0.75, 0.35, 0.20)
		end
	else
		gcdIcon:SetTexture(DEFAULT_ICON)
		gcdIcon:SetVertexColor(0.35, 0.35, 0.35)
		gcdName:SetText("|cff777777no casts yet|r")
		gcdName:SetTextColor(0.5, 0.5, 0.5)
		gcdTime:SetText("")
		gcdBar:SetWidth(1)
		gcdBar:SetColorTexture(0.25, 0.75, 0.35, 0.10)
	end

	-- history rows (no timestamps: just icon + name, older ones dimmed).
	-- The cast already shown in the GCD row is skipped, so the same ability
	-- never appears twice (Thunder Clap in the GCD row and again below it).
	local topItem = (gcdItem and now < gcdEnd) and gcdItem or last
	local shown = {}
	for _, h in ipairs(history) do
		if h ~= topItem then shown[#shown + 1] = h end
		if #shown >= MAX_HISTORY then break end
	end
	for i = 1, MAX_HISTORY do
		local row = rows[i]
		local item = shown[i]
		if item then
			row.icon:Show()
			row.icon:SetTexture(item.icon or DEFAULT_ICON)
			if i == 1 then
				row.icon:SetVertexColor(1, 1, 1)
				row.bg:SetColorTexture(0.20, 0.20, 0.26, 0.70)
				row.name:SetText("|cffffffff" .. clip(item.name, NAME_CHARS) .. "|r")
				row.name:SetTextColor(1, 1, 1)
			else
				local dim = 1 - (i - 1) * 0.13
				row.icon:SetVertexColor(dim, dim, dim)
				row.bg:SetColorTexture(0.12, 0.12, 0.15, 0.55)
				row.name:SetText(clip(item.name, NAME_CHARS))
				row.name:SetTextColor(dim, dim, dim)
			end
		else
			row.icon:Hide()
			row.bg:SetColorTexture(0.08, 0.08, 0.10, 0.35)
			row.name:SetText("")
		end
	end
end

local acc = 0
frame:SetScript("OnUpdate", function(self, elapsed)
	acc = acc + elapsed
	if acc < 0.03 then return end
	acc = 0
	if self:IsShown() then S.Refresh() end
end)

-- ── show / hide / init ────────────────────────────────────────────────────
function S.Show()
	streamerDB().show = true
	frame:Show()
	S.Refresh()
end

function S.Hide()
	streamerDB().show = false
	frame:Hide()
end

function S.Toggle()
	if frame:IsShown() then S.Hide() else S.Show() end
end

local function warmCache()
	-- remember name + icon for every rotation spell now, while names are
	-- plain (in combat they can be secret)
	for _, trig in ipairs(SS.Triggers or {}) do
		local e = trig.Entry
		if e then
			local sid
			if e.kind == "spell" then sid = e.spellID
			elseif e.kind == "macro" then sid = R.MacroSpellID(e.macro) end
			if sid then infoFor(sid) end
		end
	end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
ev:SetScript("OnEvent", function(self, event, ...)
	if event == "PLAYER_LOGIN" then
		loadOffGcd()
		local db = streamerDB()
		if db.pos then
			local p = db.pos
			frame:ClearAllPoints()
			frame:SetPoint(p.point or "CENTER", UIParent, p.relPoint or "CENTER", p.x or -420, p.y or 120)
		end
		warmCache()
		if db.show == false then frame:Hide() else frame:Show() end
		S.Refresh()
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local unit, _, spellID = ...
		if unit == "player" then addCast(spellID) end
	end
end)

-- called by the editor / rotation changes so newly added spells get cached
function S.WarmCache()
	warmCache()
end
