"""Probe: run the reader's beacon locate() and report what the memory scan found.

Usage: python locate_probe.py
Read-only (ReadProcessMemory): forces a fresh scan and prints the diagnostics
the reader logs (hits, found, failed reads, anchor, missing channels) plus the
decoded state.
"""
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
READER = os.path.join(os.path.dirname(HERE), "SophieScript2Reader")
sys.path.insert(0, READER)

import ss2reader as r  # noqa: E402
from wowmem import WowMem  # noqa: E402


def main():
    mem = WowMem()
    bc = r.Beacons.__new__(r.Beacons)
    bc.m = mem
    bc.addrs = {}
    bc.anchor = None
    t = time.time()
    bc.locate()
    print(f"scan {time.time() - t:.1f}s")
    print(f"found {len(bc.addrs)}/{len(r.CHANNELS)} channels anchor={hex(bc.anchor) if bc.anchor else None}")
    print("diag:", getattr(bc, "diag", ""))
    print("missing:", getattr(bc, "missing", []))
    print(r.describe(bc.read()))


if __name__ == "__main__":
    main()
