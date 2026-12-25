"""Read the SophieScript2 beacon channels out of Wow.exe memory.

The addon (Beacon.lua) keeps one StatusBar per channel; each bar's `max` is a
unique magic float (123456000 + (i-1)*8) and the C++ widget stores [max][value]
as two adjacent float32s, so the secret number is the float right after the
magic max.

The calibrate channel holds a plain 777, which confirms the offset; candidate
hits are also filtered by "value looks sane" and "address near the calibrate
widget" (all bars are created together, so they live in the same heap area).
"""
import struct
from wowmem import WowMem

CHANNELS = [
    "health", "healthMax", "power", "powerMax", "targetHealth",
    "targetHealthMax", "enemyCount", "inCombat", "targetExists",
    "calibrate", "dead", "targetIsEnemy", "nameplateCount", "petCount",
]
MAGIC = 123456000
STEP = 8


def magic_for(index):
    return float(MAGIC + (index - 1) * STEP)


def _sane(v):
    return v is not None and v == v and -1.0 <= v <= 1e7


class Beacons:
    def __init__(self, mem):
        self.m = mem
        self.addrs = {}
        self.locate()

    def locate(self):
        m = self.m
        hits_by_channel = {}
        for i, name in enumerate(CHANNELS, 1):
            raw = m.find(struct.pack('<f', magic_for(i)), max_hits=400)
            good = []
            for h in raw:
                b = m.read(h + 4, 4)
                if not b:
                    continue
                v = struct.unpack('<f', b)[0]
                if _sane(v):
                    good.append((h, v))
            hits_by_channel[name] = good
        anchor = None
        for h, v in hits_by_channel.get("calibrate", []):
            if abs(v - 777.0) < 0.5:
                anchor = h
                break
        if anchor is None:
            anchor = hits_by_channel.get("calibrate", [(None, None)])[0][0]
        self.anchor = anchor
        self.addrs = {}
        for name, good in hits_by_channel.items():
            if not good:
                continue
            if anchor is None:
                self.addrs[name] = good[0][0]
            else:
                self.addrs[name] = min(good, key=lambda hv: abs(hv[0] - anchor))[0]
        return self.addrs

    def read(self):
        out = {}
        for name, addr in self.addrs.items():
            b = self.m.read(addr + 4, 4)
            out[name] = struct.unpack('<f', b)[0] if b else None
        return out


if __name__ == '__main__':
    m = WowMem()
    bc = Beacons(m)
    print('anchor (calibrate widget):', hex(bc.anchor) if bc.anchor else None)
    print('channels found:', len(bc.addrs), 'of', len(CHANNELS))
    vals = bc.read()
    for name in CHANNELS:
        a = bc.addrs.get(name)
        print(f'  {name:16s} {vals.get(name)!r:10} @ {a:#x}' if a else f'  {name:16s} MISSING')
