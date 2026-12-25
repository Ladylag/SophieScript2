import struct
from wowmem import WowMem
m = WowMem()
base, size = m.module_base('Wow.exe')
td = 0x7ff77123a0f8
rva = td - base
print('rva', hex(rva))
hits = m.find(struct.pack('<I', rva), max_hits=30, start=base, end=base + size)
print('rva hits', [hex(h) for h in hits])
for h in hits[:10]:
    print(hex(h), m.read(h - 16, 48).hex(' '))
