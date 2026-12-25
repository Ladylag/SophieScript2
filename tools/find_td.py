import struct
from wowmem import WowMem
m = WowMem()
base, size = m.module_base('Wow.exe')
for td in (0x7ff77123a0f8, 0x7ff77123a0f0):
    hits = m.find(struct.pack('<Q', td), max_hits=20, start=base, end=base + size)
    print(hex(td), 'qword hits', [hex(h) for h in hits])
    for h in hits[:5]:
        print('  around', hex(h), m.read(h - 24, 56).hex(' '))
