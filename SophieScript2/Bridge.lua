-- SophieScript2 / Bridge.lua
-- The bridge between the addon and the AutoHotkey watcher:
--   * a 4x4 pixel frame pinned to the very top-left of the screen. Its red
--     channel carries the index (1-based) of the active trigger; 0 = nothing.
--   * one key binding per trigger ("SPELL <name>"), so pressing that key
--     casts the trigger's spell.
-- The key list MUST stay in the same order as the keys table in
-- SophieScriptWatcher.ahk.

local SS = _G.SophieScript2
local Br = {}
SS.Bridge = Br

Br.SIZE = 4
Br.index = 0

-- Keys the watcher knows how to press (index i in SS.Triggers -> Keys[i]).
Br.Keys = {
	"F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
	"SHIFT-F1", "SHIFT-F2", "SHIFT-F3", "SHIFT-F4", "SHIFT-F5", "SHIFT-F6",
	"SHIFT-F7", "SHIFT-F8", "SHIFT-F9", "SHIFT-F10", "SHIFT-F11", "SHIFT-F12",
}

function Br:Init()
	local f = CreateFrame("Frame", "SophieScript2Bridge", UIParent)
	f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
	f:SetSize(self.SIZE, self.SIZE)
	f:SetFrameStrata("TOOLTIP")
	f:SetFrameLevel(100)
	local tex = f:CreateTexture(nil, "OVERLAY")
	tex:SetAllPoints()
	tex:SetColorTexture(0, 0, 0, 1)
	f:Show()
	self.frame = f
	self.tex = tex
	self:SetIndex(0)
end

function Br:SetIndex(i)
	i = i or 0
	if i == self.index then return end
	self.index = i
	if i <= 0 then
		self.tex:SetColorTexture(0, 0, 0, 1)
	else
		self.tex:SetColorTexture(i / 255, 0, 0, 1)
	end
end

-- ── Reading the player's real key bindings ──────────────────────────────
--
-- The reader presses whatever key the addon tells it to (beacon channels
-- key1..keyN carry a numeric key code).  This table is the shared key-code
-- vocabulary: code = base * 8 + mods, mods: 1 SHIFT, 2 CTRL, 4 ALT.
-- It MUST stay in sync with KEY_NAMES / SCAN in SophieScript2Reader/ss2reader.py.
Br.KeyIds = {
	["1"] = 1, ["2"] = 2, ["3"] = 3, ["4"] = 4, ["5"] = 5,
	["6"] = 6, ["7"] = 7, ["8"] = 8, ["9"] = 9, ["0"] = 10,
	["-"] = 11, ["="] = 12,
	["F1"] = 13, ["F2"] = 14, ["F3"] = 15, ["F4"] = 16, ["F5"] = 17, ["F6"] = 18,
	["F7"] = 19, ["F8"] = 20, ["F9"] = 21, ["F10"] = 22, ["F11"] = 23, ["F12"] = 24,
	["A"] = 25, ["B"] = 26, ["C"] = 27, ["D"] = 28, ["E"] = 29, ["F"] = 30, ["G"] = 31,
	["H"] = 32, ["I"] = 33, ["J"] = 34, ["K"] = 35, ["L"] = 36, ["M"] = 37, ["N"] = 38,
	["O"] = 39, ["P"] = 40, ["Q"] = 41, ["R"] = 42, ["S"] = 43, ["T"] = 44, ["U"] = 45,
	["V"] = 46, ["W"] = 47, ["X"] = 48, ["Y"] = 49, ["Z"] = 50,
	[";"] = 51, ["'"] = 52, [","] = 53, ["."] = 54, ["/"] = 55, ["\\"] = 56,
	["["] = 57, ["]"] = 58, ["`"] = 59, ["SPACE"] = 60, ["TAB"] = 61,
}
local KEY_MODS = { SHIFT = 1, CTRL = 2, ALT = 4 }

-- "SHIFT-F3" -> 15*8+1 = 121; unknown keys -> 0.
function Br:KeyCode(key)
	if type(key) ~= "string" or key == "" then return 0 end
	local s = key:upper()
	local mod = 0
	while true do
		local m, rest = s:match("^(%a+)%-(.+)$")
		if not m then break end
		local bitv = KEY_MODS[m]
		if not bitv then break end
		mod = mod + bitv
		s = rest
	end
	local base = Br.KeyIds[s]
	if not base then return 0 end
	return base * 8 + mod
end

-- Action bar button frames -> the binding name that casts them.
Br.BARS = {
	{ "ActionButton", "ACTIONBUTTON", 12 },
	{ "MultiBarBottomLeftButton", "MULTIACTIONBAR1BUTTON", 12 },
	{ "MultiBarBottomRightButton", "MULTIACTIONBAR2BUTTON", 12 },
	{ "MultiBarRightButton", "MULTIACTIONBAR3BUTTON", 12 },
	{ "MultiBarLeftButton", "MULTIACTIONBAR4BUTTON", 12 },
	{ "MultiBar5Button", "MULTIACTIONBAR5BUTTON", 12 },
	{ "MultiBar6Button", "MULTIACTIONBAR6BUTTON", 12 },
	{ "MultiBar7Button", "MULTIACTIONBAR7BUTTON", 12 },
	{ "StanceButton", "BONUSACTIONBUTTON", 10 },
	{ "PetActionButton", "PETACTIONBUTTON", 10 },
}

-- Does action bar slot `slot` hold what trigger `trig` refers to?
function Br:SlotMatches(slot, trig)
	local t, id = GetActionInfo(slot)
	if not t then return false end
	if trig.Spell and t == "spell" and id == trig.Spell then return true end
	if trig.Item and t == "item" then
		local iid = id
		if type(id) == "string" then iid = tonumber(id:match("item:(%d+)")) end
		if iid == trig.Item then return true end
	end
	if trig.Macro and t == "macro" then
		local ok, name = pcall(GetMacroInfo, id)
		if ok and name == trig.Macro then return true end
	end
	return false
end

-- The key the player presses for an entry that sits on an action bar.
-- Returns key, binding name.
function Br:ScanActionBars(trig)
	for _, bar in ipairs(Br.BARS) do
		for n = 1, bar[3] do
			local f = _G[bar[1] .. n]
			if f then
				-- ActionButton1.action == 1, MultiBarBottomLeftButton1.action == 61, ...
				local slot = f.action
				if not slot and f.GetAttribute then slot = f:GetAttribute("action") end
				if type(slot) == "string" then slot = tonumber(slot) end
				if slot and self:SlotMatches(slot, trig) then
					local bname = bar[2] .. n
					local key = GetBindingKey(bname)
					if key and self:KeyCode(key) > 0 then
						return key, bname
					end
				end
			end
		end
	end
	return nil
end

-- The binding name ("SPELL <name>" / "ITEM <name>" / "MACRO <name>") an
-- entry needs, or nil when we cannot name it.
function Br:BindingString(trig)
	if trig.Macro then return "MACRO " .. trig.Macro end
	local e = trig.Entry
	if trig.Spell then
		local name = e and e.name
		if not name or name == "" then
			local ok, n = pcall(C_Spell.GetSpellName, trig.Spell)
			if ok and type(n) == "string" then name = n end
		end
		if name and name ~= "" then return "SPELL " .. name end
	elseif trig.Item then
		local name = e and e.name
		if not name or name == "" then
			local ok, n = pcall(C_Item.GetItemNameByID, trig.Item)
			if ok and type(n) == "string" then name = n end
		end
		if name and name ~= "" then return "ITEM " .. name end
	end
	return nil
end

-- Find the key the player already uses for an entry: action bar first, then
-- a direct "SPELL/ITEM/MACRO <name>" binding (Key Bindings -> Other).
function Br:FindKey(trig)
	local ok, key = pcall(self.ScanActionBars, self, trig)
	if ok and key then return key, "bar" end
	local bs = self:BindingString(trig)
	if bs then
		local k = GetBindingKey(bs)
		if k and self:KeyCode(k) > 0 then
			local s = bs:match("^(%a+)")
			return k, (s or "bind"):lower()
		end
	end
	return nil
end

-- Keys we may hand out for an entry that has no binding of its own.  Only
-- keys that are completely unbound (GetBindingAction == "") are used, so we
-- never overwrite anything the player relies on; RESERVED is an extra guard.
-- Auto keys are plain F-keys and SHIFT-modified ones only: ALT / CTRL combos
-- were awkward in game (Alt taps the UI / Ctrl combos), so they are not used.
-- F1..F4 are banned in every form (plain and SHIFT-): they are the hotkeys
-- that switch computers in global.ahk, so a press would also change machine.
Br.BANNED_KEYS = {}
for i = 1, 4 do
	Br.BANNED_KEYS["F" .. i] = true
	Br.BANNED_KEYS["SHIFT-F" .. i] = true
end
Br.AUTO_KEYS = {}
for i = 5, 12 do Br.AUTO_KEYS[#Br.AUTO_KEYS + 1] = "F" .. i end
for i = 5, 12 do Br.AUTO_KEYS[#Br.AUTO_KEYS + 1] = "SHIFT-F" .. i end
for i = 1, 9 do Br.AUTO_KEYS[#Br.AUTO_KEYS + 1] = "SHIFT-" .. i end

Br.RESERVED = {}
for _, k in ipairs({ "W", "A", "S", "D", "Q", "E", "R", "F", "Z", "X", "C", "V", "N", "M",
	"P", "B", "T", "Y", "H", "J", "K", "L", "O", "I", "U", "G", "TAB", "SPACE", "`" }) do
	Br.RESERVED[k] = true
end

-- First auto key that is unbound and not already used by our entries.
function Br:FreeKey(used)
	for _, k in ipairs(self.AUTO_KEYS) do
		local up = k:upper()
		if not (used and used[up]) and not self.RESERVED[up] and not self.BANNED_KEYS[up] then
			local ok, act = pcall(GetBindingAction, k)
			if ok and (act == nil or act == "") then return k end
		end
	end
	return nil
end

-- Read every entry's key binding into self.read[i] = {key, code, src}.
-- With bindMissing, entries that have no usable binding get a free key bound
-- to them (out of combat only) -- never an already-bound key.
function Br:ReadBindings(bindMissing)
	self.read = {}
	local missing = {}
	local freed = false
	for i, trig in ipairs(SS.Triggers) do
		local key, src = nil, nil
		if trig.Key then
			key, src = trig.Key, "fixed"
		else
			key, src = self:FindKey(trig)
		end
		-- an old auto-binding on a banned key (F1..F4, SHIFT-F1..F4): drop it
		-- and let the entry take a fresh key below.  Action-bar bindings are
		-- the player's own and are left alone.
		if key and src ~= "bar" and src ~= "fixed" and self.BANNED_KEYS[key:upper()] then
			if bindMissing and not InCombatLockdown() then
				pcall(SetBinding, key, nil)
				freed = true
			end
			key, src = nil, nil
		end
		local code = key and self:KeyCode(key) or 0
		if code > 0 then
			self.read[i] = { key = key, code = code, src = src }
		else
			missing[#missing + 1] = i
		end
	end

	if bindMissing and #missing > 0 and not InCombatLockdown() then
		local used = {}
		for _, r in pairs(self.read) do used[r.key:upper()] = true end
		local changed = false
		for _, i in ipairs(missing) do
			local trig = SS.Triggers[i]
			local bs = self:BindingString(trig)
			if bs then
				local key = self:FreeKey(used)
				if key and pcall(SetBinding, key, bs) then
					changed = true
					used[key:upper()] = true
					local code = self:KeyCode(key)
					if code > 0 then
						self.read[i] = { key = key, code = code, src = "auto" }
					end
				end
			end
		end
		if changed then pcall(SaveBindings, 2) end
	elseif freed then
		pcall(SaveBindings, 2)
	end

	self.boundCount = 0
	for _ in pairs(self.read) do self.boundCount = self.boundCount + 1 end
	return self.read
end

-- Key used by the watcher for trigger i: the player's real binding if we
-- could read one, else the old fixed key list.
function Br.KeyFor(i)
	local r = Br.read and Br.read[i]
	if r and r.key then return r.key end
	local trig = SS.Triggers[i]
	if trig and trig.Key then return trig.Key end
	return Br.Keys[i]
end

-- Bind every trigger to its F-key (old behaviour; kept for /ss bindall).
function Br:BindAll()
	if InCombatLockdown() then return false, "in combat" end
	local bound, failed = 0, {}
	for i, trig in ipairs(SS.Triggers) do
		local key = self.Keys[i]
		local bs = self:BindingString(trig)
		if bs and key then
			local ok = pcall(SetBinding, key, bs)
			if ok then
				bound = bound + 1
			else
				failed[#failed + 1] = trig.Name
			end
		end
	end
	pcall(SaveBindings, 2)
	self.boundCount = bound
	self.bindFailed = failed
	return true, bound, failed
end

-- The E button: a macro that picks the spell by mouseover/target and binds
-- it to key E (see Conditions.ELogic for the matching condition).
--   friendly -> Intervene, enemy -> Shield Charge, else Charge
-- CreateMacro / EditMacro only work out of combat.
Br.E_KEY = "E"
Br.E_MACRO = "SS2_E"
Br.E_MACRO_BODY = "#showtooltip Intervene\n"
	.. "/cast [@mouseover,help,nodead][@target,help,nodead] Intervene\n"
	.. "/cast [@mouseover,harm,nodead][@target,harm,nodead] Shield Charge\n"
	.. "/cast [@mouseover,harm,nodead][@target,harm,nodead] Charge"

-- Make sure the SS2_E macro exists with the right body and that E is bound to
-- it.  E is taken over once (SS.db.eBound); afterwards the binding is only
-- repaired when the macro has no key at all or E is free, so a manual rebind
-- by the player is respected.
function Br:SetupEMacro()
	if InCombatLockdown() then return false, "in combat" end
	local name = self.E_MACRO
	local body = self.E_MACRO_BODY
	local okI, idx = pcall(GetMacroIndexByName, name)
	if not okI then idx = 0 end
	if not idx or idx == 0 then
		local okC, newIdx = pcall(CreateMacro, name, 134400, body, false)
		if not okC or not newIdx or newIdx == 0 then return false, "macro not created" end
	else
		local okG, _, _, cur = pcall(GetMacroInfo, idx)
		if okG and cur ~= body then
			pcall(EditMacro, idx, nil, nil, body)
		end
	end
	local bs = "MACRO " .. name
	local curKey = GetBindingKey(bs)
	if curKey ~= self.E_KEY then
		local okA, act = pcall(GetBindingAction, self.E_KEY)
		local eFree = okA and (act == nil or act == "")
		if SS.db and (not SS.db.eBound or eFree) then
			pcall(SetBinding, self.E_KEY, bs)
			if SS.db then SS.db.eBound = true end
			pcall(SaveBindings, 2)
		end
	end
	self.eMacroOK = true
	return true
end

-- Report the key each trigger will actually be pressed with (for /ss bindings).
function Br:BindingReport()
	local out = {}
	for i, trig in ipairs(SS.Triggers) do
		local r = self.read and self.read[i]
		if r then
			out[#out + 1] = string.format("%2d %-22s key=%-10s code=%-4d via %s",
				i, trig.Name, r.key, r.code, tostring(r.src))
		else
			out[#out + 1] = string.format("%2d %-22s key=%-10s (no key -- will bind one out of combat)",
				i, trig.Name, "-")
		end
	end
	return out
end
