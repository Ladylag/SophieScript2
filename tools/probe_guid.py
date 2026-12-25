import sys, struct
sys.path.insert(0, r"C:\WoWScript\tools")
from wowmem import WowMem

m = WowMem()
base, size = m.module_base("Wow.exe")
lo, hi = base, base + size
hits = m.find(bytes.fromhex("f9c69d0900000000"), max_hits=60)
print("module", hex(base), hex(hi), "hits", len(hits))
for h in hits:
    qs = []
    for off in range(-0x20, 0x20, 8):
        v = m.u64(h + off)
        if v is None:
            qs.append("?")
        elif lo <= v < hi:
            qs.append(f"MOD+{v - base:#x}")
        else:
            qs.append(f"{v:#x}")
    print(f"{h:#x}  " + " ".join(qs))
