"""Inspect pointers inside the player object and look for health/rage values."""
import struct
from wowmem import WowMem

m = WowMem()
obj = 0x1bc0b408220
data = m.read(obj, 0x900)
ptrs = []
for i in range(0, len(data), 8):
    q = struct.unpack_from('<Q', data, i)[0]
    if 0x10000 < q < 0x7FFFFFFFFFFF and not (0x7ff000000000 <= q < 0x800000000000):
        ptrs.append((i, q))
print('heap ptrs', len(ptrs))
seen = set()
for off, q in ptrs:
    if q in seen: continue
    seen.add(q)
    t = m.read(q, 0x200)
    if not t: continue
    vals = struct.unpack('<%dI' % (len(t)//4), t)
    marks = []
    for k, v in enumerate(vals):
        if v == 321: marks.append(f'321@{k*4:#x}')
        elif v == 100: marks.append(f'100@{k*4:#x}')
    if marks:
        print(f'obj+{off:#x} -> {q:#x} :', ', '.join(marks[:12]))
