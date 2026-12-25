import struct
from wowmem import WowMem
m = WowMem()
obj = 0x1bc0b408220
data = m.read(obj, 0x800)
print('len', len(data))
for i in range(0, len(data), 8):
    q = struct.unpack_from('<Q', data, i)[0]
    lo = q & 0xFFFFFFFF
    hi = q >> 32
    mark = ''
    if lo == 321 or hi == 321: mark += ' *321*'
    if lo == 100 or hi == 100: mark += ' *100*'
    if lo == 91 or hi == 91: mark += ' *91*'
    print(f'{obj+i:#x} +{i:#05x} {q:#018x}{mark}')
