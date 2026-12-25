"""Fuller scan: find 292,292 (u32 pair) with a 100 nearby, report candidates."""
import struct
from wowmem import WowMem

m = WowMem()
needle = struct.pack('<II', 292, 292)
hits = m.find(needle, max_hits=20000)
print('292,292 hits:', len(hits))

cands = []
for h in hits:
    win = m.read(h - 0x100, 0x300)
    if not win: continue
    vals = struct.unpack('<%dI' % (len(win) // 4), win)
    c100 = sum(1 for v in vals if v == 100)
    c0 = sum(1 for v in vals if v == 0)
    if c100 and c0:
        cands.append((h, c100, c0))
print('with 100 and 0 nearby:', len(cands))
for h, a, b in cands[:60]:
    print(hex(h), a, b)
