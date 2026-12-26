"""Offline test: an entry whose spell is NOT on any action bar still gets a key.

Loads Bridge.lua in Lua (lupa) with a stubbed WoW API, sets up the real
rotation layout from the Gaming PC (entry 4 = Thunder Clap, on no bar) and
checks that Br:ReadBindings(true) binds a free key to "SPELL Thunder Clap"
and reports it as read[4] with src="auto".  A second pass checks that a
spell that IS on a bar is still read from the bar and no binding is made.

    uv run --with lupa python tools/bindtest.py
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

LUA = r'''
-- stubbed WoW API ----------------------------------------------------------
local bound = {}          -- key -> action
local keyof = {}          -- action -> key
local bars = {}           -- slot -> {type, id}

function GetActionInfo(slot) local b = bars[slot]; if b then return b[1], b[2] end return nil end
function GetBindingAction(key) return bound[string.upper(key)] or "" end
function GetBindingKey(action) return keyof[action] end
function SetBinding(key, action)
  local old = keyof[action]
  if old then bound[string.upper(old)] = nil end
  bound[string.upper(key)] = action
  keyof[action] = key
  return true
end
function SaveBindings() end
function InCombatLockdown() return false end
function GetMacroInfo() end
function GetMacroIndexByName() return 0 end
C_Spell = {}
C_Item = {}
function C_Spell.GetSpellName(id) return nil end
function C_Item.GetItemNameByID(id) return nil end

UIParent = {}
function CreateFrame()
  local f = {}
  function f.SetPoint() end
  function f.SetSize() end
  function f.SetFrameStrata() end
  function f.SetFrameLevel() end
  function f.Show() end
  function f.CreateTexture()
    local t = {}
    function t.SetAllPoints() end
    function t.SetColorTexture() end
    return t
  end
  return f
end

-- frames: 12 ActionButton slots
for n = 1, 12 do _G["ActionButton" .. n] = { action = n } end

SS = { Spells = {}, Rotation = { MAX = 24 } }
_G.SophieScript2 = SS
SS.Triggers = {
  { Name = "Shield Block", Spell = 2565, Entry = { kind = "spell", spellID = 2565, name = "Shield Block" } },
  { Name = "Thunder Clap", Spell = 6343, Entry = { kind = "spell", spellID = 6343, name = "Thunder Clap" } },
  { Name = "Taunt",        Spell = 355,  Entry = { kind = "spell", spellID = 355,  name = "Taunt" } },
  { Name = "Acquire Target", Key = "Tab", Entry = { kind = "key", key = "Tab" } },
}
-- Shield Block sits on bar slot 1, bound to "R".  Thunder Clap is on NO bar.
bars[1] = { "spell", 2565 }
SetBinding("R", "ACTIONBUTTON1")
'''

TEST = r'''
local Br = SS.Bridge
Br:Init()
Br:ReadBindings(true)
local out = {}
for i, trig in ipairs(SS.Triggers) do
  local r = Br.read[i]
  out[#out + 1] = string.format("%d %s key=%s src=%s", i, trig.Name,
    r and r.key or "-", r and r.src or "-")
end
-- no ALT / CTRL keys may ever be handed out (plain F-keys and SHIFT only)
local bad = {}
for _, k in ipairs(Br.AUTO_KEYS) do
  if k:find("ALT") or k:find("CTRL") then bad[#bad + 1] = k end
end
out[#out + 1] = "auto keys without alt/ctrl: " .. (#bad == 0 and "yes" or ("NO: " .. table.concat(bad, ",")))
-- what the bindings table now holds for Thunder Clap
out[#out + 1] = "binding SPELL Thunder Clap = " .. tostring(GetBindingKey("SPELL Thunder Clap"))
out[#out + 1] = "binding SPELL Taunt = " .. tostring(GetBindingKey("SPELL Taunt"))
out[#out + 1] = "ACTIONBUTTON1 key = " .. tostring(GetBindingKey("ACTIONBUTTON1"))
return table.concat(out, "\n")
'''


def main():
    import lupa
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(LUA)
    path = os.path.join(ROOT, "SophieScript2", "Bridge.lua").replace("\\", "/")
    lua.execute('dofile("%s")' % path)
    res = lua.execute(TEST)
    print(res)
    lines = res.splitlines()
    ok = True
    tc = [l for l in lines if l.startswith("2 Thunder Clap")][0]
    if "src=auto" not in tc:
        print("FAIL: Thunder Clap was not auto-bound")
        ok = False
    b_tc = [l for l in lines if l.startswith("binding SPELL Thunder Clap")][0]
    if b_tc.endswith("nil"):
        print("FAIL: no SPELL Thunder Clap binding was made")
        ok = False
    alt = [l for l in lines if l.startswith("auto keys without alt/ctrl")][0]
    if not alt.endswith("yes"):
        print("FAIL: ALT/CTRL keys in AUTO_KEYS -> " + alt)
        ok = False
    sb = [l for l in lines if l.startswith("1 Shield Block")][0]
    if "key=R" not in sb or "src=bar" not in sb:
        print("FAIL: Shield Block on the bar should read key=R src=bar")
        ok = False
    print("OK" if ok else "FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
