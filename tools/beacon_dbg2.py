import struct
from wowmem import WowMem

m = WowMem()
CH = ["health","healthMax","power","powerMax","targetHealth","targetHealthMax","enemyCount","inCombat","targetExists","calibrate","dead","targetIsEnemy","nameplateCount","petCount"]
for i, name in enumerate(CH, 1):
    magic = float(100000000 + (i-1)*8)
    hits = m.find(struct.pack('<f', magic), max_hits=60)
    print(f'{name:16s} magic={magic:.0f} hits={len(hits)}')
    for h in hits[:8]:
        after = m.read(h+4, 4)
        v = struct.unpack('<f', after)[0] if after else None
        print(f'    {h:#x} next={v!r}')
