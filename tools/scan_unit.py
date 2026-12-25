"""Scan for player GUID hits and look for health/power-like fields nearby."""
import struct, sys
from wowmem import WowMem

GUID = 0x099DC6F9

m = WowMem(int(sys.argv[1]) if len(sys.argv) > 1 else None)
hits = m.find(struct.pack('<Q', GUID), max_hits=200)
print('guid hits', len(hits))

def u32s(addr, n):
    b = m.read(addr, n)
    if not b: return []
    return list(struct.unpack('<%dI' % (len(b)//4), b[:len(b)//4*4]))

cands = []
for h in hits:
    base = h - 0x200
    vals = u32s(base, 0x400)
    found = {}
    for i, v in enumerate(vals):
        if v in (292, 100, 101, 99):
            found.setdefault(v, []).append(h + (i*4 - 0x200))
    if 292 in found and 100 in found:
        cands.append((h, found))

print('candidates with 292 and 100 nearby:', len(cands))
for h, f in cands[:40]:
    print(hex(h), {k: [hex(x) for x in v] for k, v in f.items()})
