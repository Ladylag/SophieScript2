import struct, sys
from wowmem import WowMem
m = WowMem()
base, size = m.module_base('Wow.exe')
hits = m.find(struct.pack('<Q', 0x099DC6F9), max_hits=300)
print('total', len(hits))
for h in hits:
    print(hex(h))
