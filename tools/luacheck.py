"""Syntax-check Lua files by compiling them with lupa's Lua runtime."""
import sys, glob
from lupa import LuaRuntime

lua = LuaRuntime()
load = lua.eval("function(src, name) local f, e = load(src, name); return f ~= nil, e end")
bad = 0
paths = sys.argv[1:]
for p in paths:
    for f in sorted(glob.glob(p)):
        src = open(f, "r", encoding="utf-8").read()
        ok, err = load(src, f)
        if not ok:
            bad += 1
            print("FAIL", f, ":", err)
        else:
            print("ok  ", f)
sys.exit(1 if bad else 0)
