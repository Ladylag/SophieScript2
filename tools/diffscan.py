"""Differential scan helper.

Usage:
  diffscan.py snap            -> collect candidate addresses (u32==100 near u32==321), save
  diffscan.py check           -> re-read candidates, print those that changed
"""
import array, pickle, struct, sys
from wowmem import WowMem

SNAP = r"C:\WoWScript\tools\diff_cands.pkl"
VAL = 100
NEAR = 321


def regions(m):
    out = []
    for base, size, prot, typ in m.regions_list():
        if size > 300 * 1024 * 1024:
            continue
        out.append((base, size, typ))
    return out


def snap(m):
    cands = []  # (base, offset)
    for base, size, typ in regions(m):
        data = m.read(base, size)
        if not data or len(data) < 0x200:
            continue
        n = len(data) // 4
        arr = array.array('I')
        arr.frombytes(data[:n * 4])
        # positions of 321
        p321 = [i for i, v in enumerate(arr) if v == NEAR]
        if not p321:
            continue
        for i, v in enumerate(arr):
            if v == VAL:
                for j in p321:
                    if abs(j - i) <= 64:
                        cands.append((base, i * 4))
                        break
    pickle.dump(cands, open(SNAP, 'wb'))
    print('candidates', len(cands))


def check(m):
    cands = pickle.load(open(SNAP, 'rb'))
    byregion = {}
    for base, off in cands:
        byregion.setdefault(base, []).append(off)
    changed = []
    for base, offs in byregion.items():
        mx = max(offs) + 4
        data = m.read(base, mx)
        if not data:
            continue
        for off in offs:
            v = struct.unpack_from('<I', data, off)[0]
            if v != VAL:
                changed.append((base + off, v))
    print('changed', len(changed))
    for a, v in changed[:200]:
        print(hex(a), v)


if __name__ == '__main__':
    m = WowMem()
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'snap'
    if cmd == 'snap':
        snap(m)
    elif cmd == 'check':
        check(m)
