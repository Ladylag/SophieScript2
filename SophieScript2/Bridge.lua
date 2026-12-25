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

-- The key the player presses for a spell that sits on an action bar (incl.
-- macros whose first spell is this one).  Returns key, binding name.
function Br:ScanActionBars(spellID, spellName)
	for _, bar in ipairs(Br.BARS) do
		for n = 1, bar[3] do
			local f = _G[bar[1] .. n]
			if f then
				-- ActionButton1.action == 1, MultiBarBottomLeftButton1.action == 61, ...
				local slot = f.action
				if not slot and f.GetAttribute then slot = f:GetAttribute("action") end
				if type(slot) == "string" then slot = tonumber(slot) end
				if slot then
					local t, id = GetActionInfo(slot)
					local match = false
					if t == "spell" and id == spellID then
						match = true
					elseif t == "macro" and spellName then
						local okM, ms = pcall(GetMacroSpell, id)
						if okM and ms == spellName then match = true end
					end
					if match then
						local bname = bar[2] .. n
						local key = GetBindingKey(bname)
						if key and self:KeyCode(key) > 0 then
							return key, bname
						end
					end
				end
			end
		end
	end
	return nil
end

-- Find the key the player uses for a spell: action bar first, then a direct
-- "SPELL <name>" binding (Key Bindings -> Other).
function Br:FindKey(spellID)
	local okN, name = pcall(C_Spell.GetSpellName, spellID)
	if not okN or type(name) ~= "string" or name == "" then name = nil end
	local ok, key, src = pcall(self.ScanActionBars, self, spellID, name)
	if ok and key then return key, src end
	if name then
		local k = GetBindingKey("SPELL " .. name)
		if k and self:KeyCode(k) > 0 then return k, "spell" end
	end
	return nil
end

-- Read every trigger's real key binding into self.read[i] = {key, code, src}.
-- With bindMissing, triggers that have no usable binding get a free F-key
-- bound to "SPELL <name>" as a fallback (out of combat only).
function Br:ReadBindings(bindMissing)
	self.read = {}
	local missing = {}
	for i, trig in ipairs(SS.Triggers) do
		local key, src = nil, nil
		if trig.Spell then
			key, src = self:FindKey(trig.Spell)
		elseif trig.Key then
			key, src = trig.Key, "fixed"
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
			local okN, name = false, nil
			if trig.Spell then okN, name = pcall(C_Spell.GetSpellName, trig.Spell) end
			if okN and type(name) == "string" and name ~= "" then
				local fallback
				for _, k in ipairs(self.Keys) do
					if not fallback and not used[k:upper()] then
						local okA, act = pcall(GetBindingAction, k)
						if okA and (act == nil or act == "") then fallback = k end
					end
				end
				fallback = fallback or self.Keys[i]
				if pcall(SetBinding, fallback, "SPELL " .. name) then
					changed = true
					used[fallback:upper()] = true
					local code = self:KeyCode(fallback)
					if code > 0 then
						self.read[i] = { key = fallback, code = code, src = "auto" }
					end
				end
			end
		end
		if changed then pcall(SaveBindings, 2) end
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
		if trig.Spell and key then
			local name = C_Spell.GetSpellName(trig.Spell)
			if name and type(name) == "string" and name ~= "" then
				local ok = pcall(SetBinding, key, "SPELL " .. name)
				if ok then
					bound = bound + 1
				else
					failed[#failed + 1] = trig.Name
				end
			else
				failed[#failed + 1] = trig.Name .. " (no name)"
			end
		end
	end
	pcall(SaveBindings, 2)
	self.boundCount = bound
	self.bindFailed = failed
	return true, bound, failed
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
			out[#out + 1] = string.format("%2d %-22s key=%-10s (unbound fallback %s)",
				i, trig.Name, "-", tostring(self.Keys[i]))
		end
	end
	return out
end
