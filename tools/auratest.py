"""Offline test of the 'aura expires within N seconds' condition.

Checks the reader-side rule (ss2reader.reader_conditions_ok) and that the
addon's Rotation.lua declares the condition and hands the spell + seconds to
the reader (R.ReaderParams).

    uv run --with lupa python tools/auratest.py
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "SophieScript2Reader"))

import ss2reader as r  # noqa: E402

FAILS = []
COUNT = [0]


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r, want %r" % (name, got, want))


def reader_cases():
    base = {"auraSoon1": 3, "auraHas1": 1, "auraExpire1": 105.0, "cdNow": 100.0,
            "health": 100, "healthMax": 100}
    check("5s left, threshold 3", r.reader_conditions_ok(base, 1), False)
    s = dict(base, auraExpire1=103.0)
    check("3s left, threshold 3", r.reader_conditions_ok(s, 1), True)
    s = dict(base, auraExpire1=100.5)
    check("0.5s left", r.reader_conditions_ok(s, 1), True)
    s = dict(base, auraHas1=0)
    check("aura missing counts as due", r.reader_conditions_ok(s, 1), True)
    s = dict(base, auraExpire1=0)
    check("permanent aura never due", r.reader_conditions_ok(s, 1), False)
    s = dict(base, auraSoon1=0)
    check("no condition", r.reader_conditions_ok(s, 1), True)


def addon_cases():
    import lupa
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("""
        SS = { Rotation = { MAX = 24 }, Spells = {}, Triggers = {}, Buffs = {},
               C = { Aura = function() return false end } }
        _G.SophieScript2 = SS
        function CreateFrame() return { SetSize=function() end } end
        C_Spell = {
            GetSpellInfo = function(id)
                if id == 132404 then return { name = "Shield Block", iconID = 1 } end
                return nil
            end,
            GetSpellTexture = function() return nil end,
        }
    """)
    for f in ("Rotation.lua",):
        path = os.path.join(ROOT, "SophieScript2", f).replace("\\", "/")
        lua.execute('dofile("%s")' % path)
    d = lua.eval('SS.Rotation.COND["auraExpiresSoon"]')
    check("condition registered", bool(d), True)
    check("condition kind", d.kind, "spellnum")
    check("condition is reader-side", d.reader, True)
    p = lua.eval('SS.Rotation.ReaderParams({ conds = { { type = "auraExpiresSoon", spell = 132404, n = 2 } } })')
    check("ReaderParams auraSpell", p.auraSpell, 132404)
    check("ReaderParams auraSecs", p.auraSecs, 2)
    p2 = lua.eval('SS.Rotation.ReaderParams({ conds = { { type = "auraExpiresSoon", spell = 132404, n = 2 },'
                  ' { type = "auraExpiresSoon", spell = 190456, n = 5 } } })')
    check("first aura condition wins", (p2.auraSpell, p2.auraSecs), (132404, 2))
    ev = lua.eval('SS.Rotation.EvalCond({ conds = {} }, { type = "auraExpiresSoon", spell = 132404, n = 2 })')
    check("EvalCond defers to reader", ev, True)
    txt = lua.eval('SS.Rotation.CondText({ type = "auraExpiresSoon", spell = 132404, n = 2 })')
    check("CondText mentions seconds", "2s" in txt, True)


def main():
    reader_cases()
    addon_cases()
    if FAILS:
        for f in FAILS:
            print("FAIL " + f)
        return 1
    print("ok   aura-expiry condition: %d assertions passed" % COUNT[0])
    return 0


if __name__ == "__main__":
    sys.exit(main())
