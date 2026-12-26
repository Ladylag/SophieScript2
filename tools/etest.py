"""Offline test of the E button (Intervene / Shield Charge / Charge).

Covers Conditions.ELogic (which unit and spell E would use, and whether the
cast would land), the "E: intervene / charge" condition, Rotation's one-time
E entry, and Bridge.SetupEMacro (the SS2_E macro + E binding).

    uv run --with lupa python tools/etest.py
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

FAILS = []
COUNT = [0]


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r, want %r" % (name, got, want))


LUA = r'''
-- stubbed WoW API ----------------------------------------------------------
unitExists, dead, friend, cdOn, usable, rangeOk = {}, {}, {}, {}, {}, {}
inRange, auras = {}, {}
C_Spell = {
  IsSpellInRange = function(sid, u) return rangeOk[sid] ~= false end,
  IsSpellUsable = function(sid) return usable[sid] ~= false, false end,
  GetSpellCooldown = function(sid) return { isActive = cdOn[sid] == true } end,
  GetSpellInfo = function() return nil end,
  GetSpellTexture = function() return nil end,
  GetSpellName = function() return nil end,
}
C_SpellBook = { IsSpellKnown = function(sid) return true end }
function UnitExists(u) return unitExists[u] == true end
function UnitIsDead(u) return dead[u] == true end
function UnitIsGhost(u) return false end
function UnitIsUnit(a, b) return a == b end
function UnitInRange(u) return inRange[u] ~= false end
C_UnitAuras = {
  GetAuraDataByIndex = function(u, i)
    local list = auras[u]
    if not list or not list[i] then return nil end
    return { spellId = list[i] }
  end,
}
function UnitIsFriend(a, b) return friend[b] == true end
function UnitCanAttack(a, b) return friend[b] ~= true end
function UnitAffectingCombat() return true end
function UnitName() return "mob" end
function UnitHealth() return 100 end
function UnitHealthMax() return 100 end
function UnitPower() return 50 end
function UnitPowerMax() return 130 end
function GetTime() return 1000 end
function InCombatLockdown() return false end
function CreateFrame()
  local f = {}
  function f.SetPoint() end
  function f.SetSize() end
  function f.SetFrameStrata() end
  function f.SetFrameLevel() end
  function f.SetAlpha() end
  function f.SetMinMaxValues() end
  function f.SetValue() end
  function f.Show() end
  function f.Hide() end
  function f.SetScript() end
  function f.RegisterEvent() end
  function f.CreateTexture()
    local t = {}
    function t.SetAllPoints() end
    function t.SetColorTexture() end
    return t
  end
  function f.CreateFontString()
    local s = {}
    function s.SetPoint() end
    function s.SetText() end
    return s
  end
  return f
end
UIParent = CreateFrame()

SS = { Rotation = { MAX = 24 }, Triggers = {}, version = "test" }
_G.SophieScript2 = SS
'''

TEST_ELOGIC = r'''
local C = SS.C
local function reset()
  unitExists, dead, friend, cdOn, usable, rangeOk = {}, {}, {}, {}, {}, {}
  inRange, auras = {}, {}
end
local out = {}
local function t(name, want)
  local got = C.ELogic() == true
  out[#out + 1] = (got == want and "ok " or "FAIL ") .. name .. " got=" .. tostring(got) .. " want=" .. tostring(want)
end

reset(); t("no units", false)

reset(); unitExists.mouseover, unitExists.target = true, true
friend.mouseover, friend.target = true, false
t("friendly mouseover over enemy target -> intervene", true)
cdOn[3411] = true
t("intervene on cooldown -> false", false)

reset(); unitExists.target = true; friend.target = false
t("enemy target, shield charge up -> true", true)
rangeOk[385952] = false
t("shield charge off cooldown but out of range -> false (charge is shorter)", false)
rangeOk[385952] = nil
cdOn[385952] = true
t("shield charge on cooldown -> charge", true)
cdOn[100] = true
t("both on cooldown -> false", false)

reset(); unitExists.mouseover, unitExists.target = true, true
friend.mouseover, friend.target = false, true
cdOn[3411] = true
t("enemy mouseover beats friendly target", true)  -- would be false if the target were used
cdOn[3411] = nil

reset(); unitExists.target = true; friend.target = true
t("friendly target -> intervene", true)
cdOn[3411] = true
t("friendly target, intervene on cooldown", false)

-- the condition and its EvalCond branch
local okCond = SS.Rotation.COND["eTarget"] ~= nil
out[#out + 1] = (okCond and "ok " or "FAIL ") .. "eTarget condition registered"
reset(); unitExists.target = true; friend.target = false
local ev = SS.Rotation.EvalCond({}, { type = "eTarget" })
out[#out + 1] = (ev == true and "ok " or "FAIL ") .. "EvalCond eTarget follows ELogic (" .. tostring(ev) .. ")"
reset()
local ev2 = SS.Rotation.EvalCond({}, { type = "eTarget" })
out[#out + 1] = (ev2 == false and "ok " or "FAIL ") .. "EvalCond eTarget false with no units"

-- the E button is manual: an earlier auto-press E entry is switched off once
SS.db = { rotations = { { name = "t", entries = {
  { id = 1, kind = "key", key = "E", name = "E: Intervene / Charge", enabled = true,
    conds = { { type = "eTarget" } } } } } }, active = 1, nextId = 10 }
reset(); unitExists.target = true; friend.target = false   -- E would otherwise be eligible
local off = SS.Rotation.MigrateEEntry()
local again = SS.Rotation.MigrateEEntry()
local e = SS.db.rotations[1].entries[1]
out[#out + 1] = (off == true and again == false and e.enabled == false and "ok " or "FAIL ") .. "MigrateEEntry switches the auto E entry off once"
out[#out + 1] = (SS.Rotation.EvalEntry(e) == false and "ok " or "FAIL ") .. "disabled E entry is never eligible"
SS.Rotation.Rebuild()
local trig = SS.Triggers[1]
out[#out + 1] = (trig and trig.Key == "E" and "ok " or "FAIL ") .. "trigger carries Key=E"

-- party-missing aura condition (Battle Shout)
SS.Spells.BattleShout = 6673
reset()
unitExists.player, unitExists.party1 = true, true
auras.player = { 6673 }
auras.party1 = {}
local function missing() return SS.Rotation.EvalCond({}, { type = "auraMissingParty", spell = 6673 }) end
out[#out + 1] = (SS.Rotation.COND["auraMissingParty"] ~= nil and "ok " or "FAIL ") .. "auraMissingParty condition registered"
out[#out + 1] = (missing() == true and "ok " or "FAIL ") .. "party1 missing battle shout -> true"
auras.party1 = { 6673 }
out[#out + 1] = (missing() == false and "ok " or "FAIL ") .. "party1 has it -> false"
auras.party1 = {}
inRange.party1 = false
out[#out + 1] = (missing() == false and "ok " or "FAIL ") .. "party1 out of range -> false"
inRange.party1 = nil
auras.party1 = { 6673 }
dead.party1 = true
out[#out + 1] = (missing() == false and "ok " or "FAIL ") .. "dead party1 ignored"
dead.party1 = nil
unitExists.party2 = true; auras.party2 = {}
out[#out + 1] = (missing() == true and "ok " or "FAIL ") .. "party2 missing -> true"
auras.party2 = { 6673 }
unitExists.raid1 = true; auras.raid1 = {}
out[#out + 1] = (missing() == true and "ok " or "FAIL ") .. "raid1 missing -> true"
auras.raid1 = { 6673 }
out[#out + 1] = (missing() == false and "ok " or "FAIL ") .. "everyone has it -> false"

return table.concat(out, "\n")
'''

TEST_MACRO = r'''
local Br = SS.Bridge
local created, edited, bound = 0, 0, {}
local macros = {}
function GetMacroIndexByName(name) return macros[name] end
function CreateMacro(name, icon, body)
  created = created + 1
  macros[name] = created
  macroBody = macroBody or {}
  macroBody[created] = body
  return created
end
function EditMacro(idx, name, icon, body) edited = edited + 1; macroBody[idx] = body end
function GetMacroInfo(idx) return "SS2_E", 134400, macroBody[idx] end
local cur = {}
function GetBindingKey(action) return cur[action] end
function GetBindingAction(key) for a, k in pairs(cur) do if k == key then return a end end return "" end
function SetBinding(key, action)
  for a, k in pairs(cur) do if k == key or a == action then cur[a] = nil end end
  if action then cur[action] = key end
  bound[#bound + 1] = tostring(key) .. "=" .. tostring(action)
end
function SaveBindings() end
SS.db = {}
local ok1 = Br:SetupEMacro()
local ok2 = Br:SetupEMacro()
local body = macroBody[1] or ""
local out = {}
out[#out + 1] = (ok1 == true and "ok " or "FAIL ") .. "SetupEMacro ok"
out[#out + 1] = (created == 1 and "ok " or "FAIL ") .. "macro created once (created=" .. created .. ")"
out[#out + 1] = (edited == 0 and "ok " or "FAIL ") .. "no edit when body matches (edited=" .. edited .. ")"
out[#out + 1] = (body:find("Intervene") and body:find("Shield Charge") and body:find("Charge") and "ok " or "FAIL ") .. "body has all three spells"
out[#out + 1] = (cur["MACRO SS2_E"] == "E" and "ok " or "FAIL ") .. "E bound to MACRO SS2_E (" .. tostring(cur["MACRO SS2_E"]) .. ")"
out[#out + 1] = (#body <= 255 and "ok " or "FAIL ") .. "macro body fits 255 chars (" .. #body .. ")"
-- a manual rebind after the first setup is respected
cur["MACRO SS2_E"] = nil
cur["MACRO OTHER"] = "E"
Br:SetupEMacro()
out[#out + 1] = (cur["MACRO OTHER"] == "E" and "ok " or "FAIL ") .. "manual rebind of E is left alone"
return table.concat(out, "\n")
'''


def run_lua(blocks, files, label):
    import lupa
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(LUA)
    for f in files:
        path = os.path.join(ROOT, "SophieScript2", f).replace("\\", "/")
        lua.execute('dofile("%s")' % path)
    for name, code in blocks:
        res = lua.execute(code)
        for line in res.splitlines():
            ok = line.startswith("ok ")
            check("%s/%s" % (label, line.split(" ", 1)[1]), ok, True)


def main():
    run_lua([("elogic", TEST_ELOGIC)],
            ["Spells.lua", "Conditions.lua", "Rotation.lua"], "elogic")
    run_lua([("macro", TEST_MACRO)], ["Bridge.lua"], "macro")
    if FAILS:
        for f in FAILS:
            print("FAIL " + f)
        return 1
    print("ok   E button: %d assertions passed" % COUNT[0])
    return 0


if __name__ == "__main__":
    sys.exit(main())
