"""Find the object list: pointers to the player object that sit in arrays of heap pointers."""
import struct
from wowmem import WowMem

m = WowMem()
base_mod, size_mod = m.module_base('Wow.exe')
obj = 0x1bc0b408220
hits = m.find(struct.pack('<Q', obj), max_hits=400)
print('ptr hits', len(hits))
for h in hits:
    win = m.read(h - 0x40, 0x90)
    if not win: continue
    qs = struct.unpack('<%dQ' % (len(win)//8), win)
    heapish = sum(1 for q in qs if 0x10000 < q < 0x7FFFFFFFFFFF and not (0x7ff000000000 <= q < 0x800000000000))
    modish = sum(1 for q in qs if base_mod <= q < base_mod + size_mod)
    print(f'{h:#x} idx_in_win={(0x40)//8} heapish={heapish} modish={modish}')
