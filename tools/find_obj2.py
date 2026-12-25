"""Dedupe: unique object bases near GUID hits with vtable-ish first qword."""
import array, bisect, collections, struct
from wowmem import WowMem

m = WowMem()
base_mod, size_mod = m.module_base('Wow.exe')
hits = sorted(m.find(struct.pack('<Q', 0x099DC6F9), max_hits=5000))
print('guid hits', len(hits), flush=True)

objs = collections.Counter()
vts = {}
for base, size, prot, typ in m.regions_list():
    if size > 300 * 1024 * 1024: continue
    data = m.read(base, size)
    if not data or len(data) < 8: continue
    n = len(data) // 8
    arr = array.array('Q')
    arr.frombytes(data[:n*8])
    for i, q in enumerate(arr):
        if q < 0x10000 or q > 0x7FFFFFFFFFFF: continue
        j = bisect.bisect_left(hits, q)
        if j < len(hits) and hits[j] - q <= 0x600:
            vt = m.u64(q)
            if vt and base_mod <= vt < base_mod + size_mod:
                objs[q] += 1
                vts[q] = vt - base_mod
print('unique objs', len(objs))
for q, c in objs.most_common(60):
    print(f'{q:#x} count={c} vtable=mod+{vts[q]:#x}')
