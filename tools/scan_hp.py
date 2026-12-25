"""Find places where health(292), maxhealth(292) appear adjacent and 100 (max rage) is nearby."""
import struct
from wowmem import WowMem

m = WowMem()
needle = struct.pack('<II', 292, 292)
hits = m.find(needle, max_hits=500)
print('292,292 hits:', len(hits))

for h in hits:
    win = m.read(h - 0x80, 0x180)
    if not win:
        continue
    vals = struct.unpack('<%dI' % (len(win) // 4), win)
    idx100 = [i for i, v in enumerate(vals) if v == 100]
    idx0 = [i for i, v in enumerate(vals) if v == 0]
    if idx100:
        print(hex(h), '100 at', [hex(h - 0x80 + i * 4) for i in idx100][:6])
