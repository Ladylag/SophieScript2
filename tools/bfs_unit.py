"""BFS from the player object looking for memory that holds health (321) or rage values."""
import struct
from wowmem import WowMem

m = WowMem()
start = 0x1bc0b408220
hp_u = struct.pack('<I', 321)
hp_f = struct.pack('<f', 321.0)

visited = {}
queue = [(start, 0, '')]
found = []
while queue:
    addr, depth, path = queue.pop(0)
    if addr in visited:
        continue
    visited[addr] = depth
    data = m.read(addr, 0x400)
    if not data:
        continue
    if hp_u in data or hp_f in data:
        idx = data.find(hp_u)
        kind = 'u32'
        if idx < 0:
            idx = data.find(hp_f); kind = 'f32'
        found.append((addr, idx, kind, path))
        print('FOUND', hex(addr), kind, 'at +', hex(idx), 'path', path, flush=True)
    if depth >= 3:
        continue
    for i in range(0, len(data), 8):
        q = struct.unpack_from('<Q', data, i)[0]
        if 0x10000 < q < 0x7FFFFFFFFFFF and not (0x7ff000000000 <= q < 0x800000000000) and q not in visited:
            queue.append((q, depth + 1, path + f' -> {addr:#x}+{i:#x}'))
    if len(visited) > 4000:
        break
print('visited', len(visited), 'found', len(found))
