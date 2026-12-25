"""Find a class's vtable in a live MSVC-built Wow.exe via RTTI, then find
live objects whose vptr equals that vtable."""
import struct, sys
sys.path.insert(0, r"C:\WoWScript\tools")
from wowmem import WowMem

m = WowMem()
base, size = m.module_base("Wow.exe")


def find_vtables(class_name):
    """class_name like 'CGUnit_C' -> list of vtable addresses."""
    needle = b".?AV" + class_name.encode() + b"@@"
    tds = m.find(needle, max_hits=5, start=base, end=base + size)
    out = []
    for name_addr in tds:
        td = name_addr - 0x10
        td_rva = td - base
        # scan module for a 4-byte RVA equal to td_rva inside a COL:
        # COL = sig(4) off(4) cdoff(4) pType(RVA4) pClass(RVA4) pSelf(RVA4)
        needle4 = struct.pack("<I", td_rva)
        for col_type in m.find(needle4, max_hits=20, start=base, end=base + size):
            col = col_type - 0xC
            sig, off, cdoff = struct.unpack("<III", m.read(col, 12))
            if sig not in (0, 1):
                continue
            # find qword pointing at col
            for ref in m.find(struct.pack("<Q", col), max_hits=20, start=base, end=base + size):
                out.append((ref + 8, col, name_addr))
    return out


if __name__ == "__main__":
    cls = sys.argv[1] if len(sys.argv) > 1 else "CGUnit_C"
    vts = find_vtables(cls)
    seen = set()
    for vt, col, nm in vts:
        if vt in seen:
            continue
        seen.add(vt)
        print(f"vtable {vt:#x}  col {col:#x}  (base+{vt-base:#x})")
