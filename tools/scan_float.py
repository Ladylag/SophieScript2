"""Look for health 321 in float encoding near a 100/rage value in any encoding."""
import array, struct
from wowmem import WowMem

m = WowMem()
hp_f = struct.pack('<f', 321.0)
hp_u = struct.pack('<I', 321)
r_f = struct.pack('<f', 100.0)
r_u = struct.pack('<I', 100)

for name, needle in (('f32_321', hp_f), ('u32_321', hp_u)):
    hits = m.find(needle, max_hits=20000)
    n = 0
    samples = []
    for h in hits:
        win = m.read(h - 0x100, 0x200)
        if not win: continue
        if r_f in win or r_u in win:
            n += 1
            if len(samples) < 15:
                samples.append(hex(h))
    print(name, 'hits', len(hits), 'with rage-ish nearby', n, samples)
