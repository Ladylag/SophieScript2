"""Try alternative encodings for health=292 & maxpower=100 and see which co-locate."""
import struct
from wowmem import WowMem

m = WowMem()

encodings = {
    'u32': lambda v: struct.pack('<I', v),
    'f32': lambda v: struct.pack('<f', v),
    'f64': lambda v: struct.pack('<d', v),
    'u64': lambda v: struct.pack('<Q', v),
    'u16': lambda v: struct.pack('<H', v),
}
for name, fn in encodings.items():
    hp = fn(292)
    mp = fn(100)
    hh = m.find(hp, max_hits=4000)
    near = 0
    samples = []
    for h in hh:
        win = m.read(h - 0x100, 0x200)
        if not win: continue
        if mp in win:
            near += 1
            if len(samples) < 5:
                samples.append(hex(h))
    print(f'{name}: hp hits {len(hh)}, with maxpower nearby {near} {samples}')
