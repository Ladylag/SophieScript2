import pickle, struct, sys
from wowmem import WowMem

m = WowMem()
cands = pickle.load(open(r"C:\WoWScript\tools\diff_cands.pkl", 'rb'))
print('cands', len(cands))
for base, off in cands:
    v = m.u32(base + off)
    if v is not None and v != 100:
        print(hex(base + off), v)
