"""Check that the addon's beacon channels and the reader's CHANNELS match.

Runs Beacon.lua's channel list in Lua (lupa) with a stub SS table and
compares it, name for name and in order, with ss2reader.CHANNELS.  If these
drift apart the reader reads the wrong values for every channel after the
first mismatch.

    uv run --with lupa python tools/channelcheck.py
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "SophieScript2Reader"))

import ss2reader as r  # noqa: E402


def addon_channels():
    import lupa
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.execute("SS = { Rotation = { MAX = %d }, Spells = {}, Triggers = {}, Buffs = {} }; _G.SophieScript2 = SS" % r.N_TRIGGERS)
    lua.execute("SS.Spells = { Slam = 1464 }")
    path = os.path.join(ROOT, "SophieScript2", "Beacon.lua").replace("\\", "/")
    lua.execute('dofile("%s")' % path)
    ch = lua.eval("SS.Beacon.Channels")
    return [ch[i] for i in range(1, len(ch) + 1)]


def main():
    addon = addon_channels()
    reader = list(r.CHANNELS)
    ok = True
    if len(addon) != len(reader):
        print("MISMATCH length: addon %d channels, reader %d channels" % (len(addon), len(reader)))
        ok = False
    for i in range(max(len(addon), len(reader))):
        a = addon[i] if i < len(addon) else "<none>"
        b = reader[i] if i < len(reader) else "<none>"
        if a != b:
            print("MISMATCH at channel %d: addon %r, reader %r" % (i + 1, a, b))
            ok = False
            break
    if ok:
        print("ok   %d channels match (addon == reader)" % len(addon))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
