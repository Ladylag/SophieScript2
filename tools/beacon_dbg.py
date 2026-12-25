import struct
from wowmem import WowMem

m = WowMem()
for magic in (100000000.0, 100000008.0, 100000016.0):
    b = struct.pack('<f', magic)
    hits = m.find(b, max_hits=40)
    print('magic', magic, 'hits', len(hits))
    for h in hits[:40]:
        prev = m.read(h - 8, 8)
        pf = struct.unpack('<f', prev[:4])[0]
        print(f'   {h:#x}  prevf32={pf!r}  nextbytes={m.read(h+4,8).hex()}')
