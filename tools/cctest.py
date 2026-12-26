"""Offline test of the CC / interrupt logic (Cc.lua + the castingInterruptible
condition in Rotation.lua), with the WoW API stubbed in Lua (lupa).

    uv run --with lupa python tools/cctest.py
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

LUA = r'''
-- stubs --------------------------------------------------------------------
SS = { Spells = {}, Rotation = {} }
_G.SophieScript2 = SS
SS.Rotation.SpellInfo = function(id) return "Spell" .. tostring(id) end
SS.Rotation.MacroSpellID = function() return nil end
SS.Msg = function(s) end
SS.db = {}
C_Spell = { GetSpellCooldown = function(id) return { startTime = 0, duration = 0, isActive = false } end }
C_NamePlate = { GetNamePlates = function() return {} end }
function GetTime() return _now or 1000 end
function InCombatLockdown() return false end
function CreateFrame()
  local f = {}
  function f.RegisterEvent() end
  function f:SetScript(k, fn) f[k] = fn end
  _frame = f
  return f
end
function UnitCastingInfo(unit) return _castName, "x", 0, _castStartMs or 0, _castEndMs or 0, false, "Cast-1", _ni, _castSid end
function UnitChannelInfo(unit) return _chanName, "x", 0, _chanStartMs or 0, _chanEndMs or 0, false, _ni, _castSid end
function UnitName(unit) return _names and _names[unit] or _targetName end
function UnitCanAttack() return true end
function UnitIsDead() return false end
function UnitGUID(unit) return _guids and _guids[unit] or "Creature-0-1-2-3-12345-0000" end
function UnitIsUnit(a, b) return _isUnit and _isUnit[a] == true end
function CombatLogGetCurrentEventInfo()
  if _clog then return table.unpack(_clog) end
  return 0, "", false, "", "", 0, 0, "", "", 0, 0, 0, "", 0, ""
end
'''

TEST = r'''
local Cc = SS.Cc
local PUMMEL, SHOCKWAVE, STORMBOLT = 6552, 46968, 107570
local function entry(sid) return { kind = "spell", spellID = sid } end
local function check(label, got, want)
  print((got == want and "ok   " or "FAIL ") .. label .. "  got=" .. tostring(got) .. " want=" .. tostring(want))
end

_names = { target = "Mob A", nameplate1 = "Mob A" }

-- 1. interruptible cast, Pummel ready, no bad spells anywhere
_castName = "Fireball"; _ni = false; _castSid = 111
check("pummel allowed on interruptible cast", Cc.InterruptOK(entry(PUMMEL)), true)
check("stun held while pummel is ready",      Cc.InterruptOK(entry(SHOCKWAVE)), false)

-- 2. Pummel on cooldown, mob not CC immune -> stun allowed
C_Spell.GetSpellCooldown = function(id) return { startTime = 1, duration = 15, isActive = (id == PUMMEL) } end
_now = 1001
check("stun allowed when pummel on cooldown", Cc.InterruptOK(entry(SHOCKWAVE)), true)
check("storm bolt too",                       Cc.InterruptOK(entry(STORMBOLT)), true)

-- 3. mob CC immune -> no stun, pummel still fine
Cc.NoteImmune("Mob A", true)
_now = 1002
check("stun blocked on CC-immune mob", Cc.InterruptOK(entry(SHOCKWAVE)), false)
check("pummel still allowed",          Cc.InterruptOK(entry(PUMMEL)), true)

-- 4. hold for a bad spell: mark the spell Mob B casts
Cc.DB().bad[222] = true
Cc.RecordCast("target", 222)                 -- Mob A (target) knows a bad spell 222
_names = { target = "Mob A", nameplate1 = "Mob B" }
_now = 1003
check("nearby bad caster detected", Cc.BadCasterNearby(), true)
check("hold pummel on a non-bad cast", Cc.InterruptOK(entry(PUMMEL)), false)
_castSid = 222
_now = 1004
check("use pummel when the bad spell is being cast", Cc.InterruptOK(entry(PUMMEL)), true)

-- 5. not interruptible cast: pummel no, stun yes (not CC immune)
_names = { target = "Mob C", nameplate1 = "Mob C" }
_castName = "Big Boom"; _ni = true; _castSid = 333
_now = 1005
check("pummel blocked on non-interruptible cast", Cc.InterruptOK(entry(PUMMEL)), false)
check("stun allowed on non-interruptible cast",   Cc.InterruptOK(entry(SHOCKWAVE)), true)

-- 6. no cast at all
_castName = nil; _ni = nil; _castSid = nil
_now = 1006
check("nothing while the target is not casting", Cc.InterruptOK(entry(PUMMEL)), false)

-- 7. Pummel timing: a cast only in its last 1.25 s; a channel from 0.25 s in
_names = { target = "Mob D" }
C_Spell.GetSpellCooldown = function() return { startTime = 0, duration = 0, isActive = false } end
_castName = "Long Cast"; _castSid = 444; _ni = false; _chanName = nil
_now = 2000; _castStartMs = 2000 * 1000; _castEndMs = 2003 * 1000   -- 3 s left
check("pummel held early in a 3 s cast", Cc.InterruptOK(entry(PUMMEL)), false)
_now = 2002; _castEndMs = 2003 * 1000                               -- 1 s left
check("pummel allowed with 1 s left", Cc.InterruptOK(entry(PUMMEL)), true)
_now = 2001.8; _castEndMs = 2003 * 1000                             -- 1.2 s left
check("pummel allowed with 1.2 s left", Cc.InterruptOK(entry(PUMMEL)), true)
_now = 2001.5; _castEndMs = 2003 * 1000                             -- 1.5 s left
check("pummel held with 1.5 s left", Cc.InterruptOK(entry(PUMMEL)), false)

_castName = nil; _chanName = "Drain Life"; _chanStartMs = 3000 * 1000; _chanEndMs = 3005 * 1000
_now = 3000.1
check("pummel held 0.1 s into a channel", Cc.InterruptOK(entry(PUMMEL)), false)
_now = 3000.4
check("pummel allowed 0.4 s into a channel", Cc.InterruptOK(entry(PUMMEL)), true)
_now = 3001.0
check("pummel allowed late in a channel (no 1.25 s limit)", Cc.InterruptOK(entry(PUMMEL)), true)
_chanName = nil; _chanStartMs = nil; _chanEndMs = nil

-- 8. Spell Reflect: an enemy's single-target spell on me landing within 0.5 s
_guids = { player = "Player-1-0000", target = "Creature-0-1-2-3-12345-777" }
_names = { target = "Mob E" }
_now = 4000
_castName = "Shadow Bolt"; _castSid = 555; _ni = false
_castStartMs = 4000 * 1000; _castEndMs = 4000.4 * 1000               -- lands in 0.4 s
_isUnit = { targettarget = true }
check("reflect true: target casting at me, 0.4 s left", Cc.SpellReflectOK(), true)
_castEndMs = 4001.0 * 1000                                          -- 1.0 s left
_now = 4000.1
check("reflect false: 0.9 s left", Cc.SpellReflectOK(), false)
_now = 4000; _castEndMs = 4000.4 * 1000
_isUnit = {}                                                        -- targettarget not resolved
_clog = { 0, "SPELL_CAST_START", false, "Creature-0-1-2-3-12345-777", "Mob E", 0, 0,
          "Player-1-0000", "Sophie", 0, 0, 555, "Shadow Bolt", 1 }
_frame:OnEvent("COMBAT_LOG_EVENT_UNFILTERED")
check("reflect true via combat log dest", Cc.SpellReflectOK(), true)
_clog = { 0, "SPELL_CAST_START", false, "Creature-0-1-2-3-12345-777", "Mob E", 0, 0,
          "Creature-0-1-2-3-12345-888", "Other", 0, 0, 555, "Shadow Bolt", 1 }
Cc.castDest = {}
_frame:OnEvent("COMBAT_LOG_EVENT_UNFILTERED")
check("reflect false when the cast is aimed at someone else", Cc.SpellReflectOK(), false)
_chanName = "Mind Flay"; _chanStartMs = 4000 * 1000; _chanEndMs = 4000.3 * 1000
_castName = nil
_clog = { 0, "SPELL_CAST_START", false, "Creature-0-1-2-3-12345-777", "Mob E", 0, 0,
          "Player-1-0000", "Sophie", 0, 0, 556, "Mind Flay", 1 }
_frame:OnEvent("COMBAT_LOG_EVENT_UNFILTERED")
check("reflect true for a channel on me", Cc.SpellReflectOK(), true)
_chanName = nil

-- 9. the spellReflect condition
check("spellReflect condition registered", SS.Rotation.COND["spellReflect"] ~= nil, true)
_castName = "Shadow Bolt"; _castEndMs = 4000.4 * 1000; _now = 4000
_isUnit = { targettarget = true }
check("EvalCond spellReflect true", SS.Rotation.EvalCond({}, { type = "spellReflect" }), true)
_castEndMs = 4010 * 1000
check("EvalCond spellReflect false", SS.Rotation.EvalCond({}, { type = "spellReflect" }), false)
_castName = nil
'''

FAILS = 0


def main():
    global FAILS
    import lupa
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(LUA)
    for name in ("Rotation.lua", "Cc.lua"):
        path = os.path.join(ROOT, "SophieScript2", name).replace("\\", "/")
        lua.execute('dofile("%s")' % path)
    out = []
    lua.globals().print = lambda *a: out.append(" ".join(str(x) for x in a))
    lua.execute(TEST)
    text = "\n".join(out)
    print(text)
    FAILS = sum(1 for line in out if line.startswith("FAIL"))
    print("OK" if FAILS == 0 else "FAILED (%d)" % FAILS)
    return 0 if FAILS == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
