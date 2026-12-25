import struct
from wowmem import WowMem

m = WowMem()
base_mod, size_mod = m.module_base('Wow.exe')
for modoff in (0x4d000c0, 0x4d00688, 0x4f97a58, 0x6e67c68, 0x4f97a38, 0x494f198):
    a = base_mod + modoff
    lst = m.u64(a + 8)
    n = m.u64(a + 0x10)
    print(f'== mod+{modoff:#x} list={lst:#x} count={n}')
    if not lst or n > 200: continue
    for i in range(min(n, 40)):
        q = m.u64(lst + i*8)
        if not q: 
            print('  ', i, None); continue
        vt = m.u64(q)
        g = m.u64(q + 0x10)
        tag = ' <== PLAYER' if q == 0x1bc0b408220 else ''
        print(f'   [{i}] obj={q:#x} vt=mod+{(vt-base_mod) if vt else 0:#x} +0x10={g:#x}{tag}')
