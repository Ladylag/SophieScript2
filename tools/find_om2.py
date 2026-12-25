"""Find candidate object managers in the module's data: [x][list ptr][count]."""
import array, struct
from wowmem import WowMem

m = WowMem()
base_mod, size_mod = m.module_base('Wow.exe')
cands = []
for base, size, prot, typ in m.regions_list():
    if not (base_mod <= base < base_mod + size_mod):
        continue
    if size > 100 * 1024 * 1024:
        continue
    data = m.read(base, size)
    if not data or len(data) < 0x20: continue
    n = len(data) // 8
    arr = array.array('Q')
    arr.frombytes(data[:n*8])
    for i in range(1, n - 2):
        N = arr[i + 2]
        if not (1 <= N <= 300): continue
        P = arr[i + 1]
        if not (0x10000 < P < 0x7FFFFFFFFFFF) or (0x7ff000000000 <= P < 0x800000000000):
            continue
        # check the list
        lst = m.read(P, min(N, 8) * 8)
        if not lst: continue
        qs = struct.unpack('<%dQ' % (len(lst)//8), lst)
        good = 0
        for q in qs:
            if 0x10000 < q < 0x7FFFFFFFFFFF and not (0x7ff000000000 <= q < 0x800000000000):
                vt = m.u64(q)
                if vt and base_mod <= vt < base_mod + size_mod:
                    good += 1
        if good >= 1:
            cands.append((base + i*8, P, N, good))
            print(f'cand at {base+i*8:#x} (mod+{base+i*8-base_mod:#x}) list={P:#x} count={N} good={good}', flush=True)
print('total', len(cands))
