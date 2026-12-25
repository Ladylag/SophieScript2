"""Find windows holding health=321, maxhealth=321, power=100, maxpower=100."""
import struct
from wowmem import WowMem

m = WowMem()
hits = m.find(struct.pack('<I', 321), max_hits=20000)
print('321 hits', len(hits))
cands = []
for h in hits:
    win = m.read(h - 0x100, 0x240)
    if not win: continue
    vals = struct.unpack('<%dI' % (len(win)//4), win)
    n321 = sum(1 for v in vals if v == 321)
    n100 = sum(1 for v in vals if v == 100)
    if n321 >= 2 and n100 >= 2:
        cands.append((h, n321, n100))
print('cands', len(cands))
for c in cands[:80]:
    print(hex(c[0]), c[1], c[2])
