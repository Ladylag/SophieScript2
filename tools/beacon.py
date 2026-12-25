import struct
from wowmem import WowMem

m = WowMem()
magic = 123456789.0
b = struct.pack('<f', magic)
print('f32 pattern', b.hex())
hits = m.find(b, max_hits=50)
print('f32 hits', len(hits), [hex(h) for h in hits])
bd = struct.pack('<d', magic)
hitsd = m.find(bd, max_hits=50)
print('f64 hits', len(hitsd), [hex(h) for h in hitsd])
for h in hits[:10]:
    print('--- around', hex(h))
    d = m.read(h - 0x40, 0x90)
    for i in range(0, len(d), 8):
        q = struct.unpack_from('<Q', d, i)[0]
        f = struct.unpack_from('<f', d, i)[0]
        print(f'  {h-0x40+i:#x} {q:#018x}  f32={f:.4g}')
for h in hitsd[:10]:
    print('--- f64 around', hex(h))
    d = m.read(h - 0x40, 0x90)
    for i in range(0, len(d), 8):
        q = struct.unpack_from('<Q', d, i)[0]
        f = struct.unpack_from('<d', d, i)[0]
        print(f'  {h-0x40+i:#x} {q:#018x}  f64={f:.6g}')
