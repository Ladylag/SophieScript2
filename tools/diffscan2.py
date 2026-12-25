"""Wide differential scan on a single value (default 100)."""
import array, pickle, struct, sys
from wowmem import WowMem

SNAP = r"C:\WoWScript\tools\diff100.pkl"
VAL = int(sys.argv[2]) if len(sys.argv) > 2 else 100

m = WowMem()
if sys.argv[1] == 'snap':
    hits = []  # (base<<32)|off as python ints
    total = 0
    for base, size, prot, typ in m.regions_list():
        if size > 300 * 1024 * 1024:
            continue
        data = m.read(base, size)
        if not data or len(data) < 4:
            continue
        n = len(data) // 4
        arr = array.array('I')
        arr.frombytes(data[:n * 4])
        for i, v in enumerate(arr):
            if v == VAL:
                hits.append((base << 32) | (i * 4))
    pickle.dump(hits, open(SNAP, 'wb'))
    print('hits', len(hits))
else:
    hits = pickle.load(open(SNAP, 'rb'))
    byreg = {}
    for h in hits:
        base = h >> 32
        off = h & 0xFFFFFFFF
        byreg.setdefault(base, []).append(off)
    changed = []
    for base, offs in byreg.items():
        data = m.read(base, max(offs) + 4)
        if not data: continue
        for off in offs:
            if off + 4 <= len(data):
                v = struct.unpack_from('<I', data, off)[0]
                if v != VAL:
                    changed.append((base + off, v))
    print('changed', len(changed))
    for a, v in changed[:400]:
        print(hex(a), v)
