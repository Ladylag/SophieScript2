"""For every player-GUID hit, look for qwords nearby that point into Wow.exe (vtable-ish)."""
import struct
from wowmem import WowMem

m = WowMem()
modbase, modsize = m.module_base('Wow.exe')
print('module', hex(modbase), hex(modsize))
hits = m.find(struct.pack('<Q', 0x099DC6F9), max_hits=5000)
print('guid hits', len(hits))

out = []
for h in hits:
    win = m.read(h - 0x80, 0x100)
    if not win: continue
    for off in range(0, 0x100, 8):
        q = struct.unpack_from('<Q', win, off)[0]
        if modbase <= q < modbase + modsize:
            addr = h - 0x80 + off
            out.append((h, addr - h, q - modbase))
for h, rel, roff in out:
    print(hex(h), 'ptr_at_rel', hex(rel), 'mod+', hex(roff))
print(len(out))
