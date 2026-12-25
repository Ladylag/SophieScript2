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

-- Key used by the watcher for trigger i (explicit trigger.Key wins).
function Br.KeyFor(i)
	local trig = SS.Triggers[i]
	if trig and trig.Key then return trig.Key end
	return self.Keys[i]
end

-- Bind every trigger to its key. Must be called out of combat.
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

-- Report what each key is currently bound to (for /ss check).
function Br:BindingReport()
	local out = {}
	for i, trig in ipairs(SS.Triggers) do
		local key = self.Keys[i]
		if key then
			local ok, action = pcall(GetBindingAction, key)
			out[#out + 1] = string.format("%2d %-22s %-10s -> %s", i, trig.Name, key,
				ok and tostring(action) or "?")
		end
	end
	return out
end
