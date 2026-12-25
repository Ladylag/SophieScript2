"""Minimal WoW memory helper: read / scan a live Wow.exe process from outside.

No injection, no hooks, no writes - ReadProcessMemory only (plus VirtualQueryEx
to walk the regions). Usable as a module or as a CLI:

    python wowmem.py pid
    python wowmem.py modules
    python wowmem.py find <hexbytes> [--max N]     # e.g. find f9c69d0900000000
    python wowmem.py read <addr_hex> <size>
    python wowmem.py dump <addr_hex> <size>
"""
import ctypes, ctypes.wintypes as wt, struct, sys

kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

PROCESS_VM_READ = 0x0010
PROCESS_QUERY_INFORMATION = 0x0400
MEM_COMMIT = 0x1000
PAGE_GUARD = 0x100
PAGE_NOACCESS = 0x01
READABLE = {0x02, 0x04, 0x08, 0x20, 0x40, 0x80}  # R, RW, WC, XR, XRW, XWC, X

class MEMORY_BASIC_INFORMATION(ctypes.Structure):
    _fields_ = [
        ("BaseAddress", ctypes.c_void_p),
        ("AllocationBase", ctypes.c_void_p),
        ("AllocationProtect", wt.DWORD),
        ("PartitionId", wt.WORD),
        ("RegionSize", ctypes.c_size_t),
        ("State", wt.DWORD),
        ("Protect", wt.DWORD),
        ("Type", wt.DWORD),
    ]

class MODULEINFO(ctypes.Structure):
    _fields_ = [("lpBaseOfDll", ctypes.c_void_p), ("SizeOfImage", wt.DWORD), ("EntryPoint", ctypes.c_void_p)]


def find_pid(name="Wow.exe"):
    import subprocess
    out = subprocess.check_output(["tasklist", "/FI", f"IMAGENAME eq {name}", "/FO", "CSV", "/NH"]).decode(errors="ignore")
    for line in out.splitlines():
        parts = [p.strip('"') for p in line.split('","')]
        if len(parts) >= 2 and parts[0].lower() == name.lower():
            return int(parts[1])
    return None


class WowMem:
    def __init__(self, pid=None):
        self.pid = pid or find_pid()
        if not self.pid:
            raise RuntimeError("Wow.exe not running")
        self.h = kernel32.OpenProcess(PROCESS_VM_READ | PROCESS_QUERY_INFORMATION, False, self.pid)
        if not self.h:
            raise ctypes.WinError(ctypes.get_last_error())
        self.regions = None

    def regions_list(self, refresh=False):
        if self.regions is not None and not refresh:
            return self.regions
        out = []
        addr = 0
        mbi = MEMORY_BASIC_INFORMATION()
        while addr < 0x7FFFFFFFFFFF:
            n = kernel32.VirtualQueryEx(self.h, ctypes.c_void_p(addr), ctypes.byref(mbi), ctypes.sizeof(mbi))
            if not n:
                break
            if mbi.State == MEM_COMMIT and (mbi.Protect & 0xFF) in READABLE and not (mbi.Protect & PAGE_GUARD):
                out.append((mbi.BaseAddress, mbi.RegionSize, mbi.Protect, mbi.Type))
            addr = (mbi.BaseAddress or 0) + mbi.RegionSize
        self.regions = out
        return out

    def read(self, addr, size):
        buf = ctypes.create_string_buffer(size)
        got = ctypes.c_size_t(0)
        ok = kernel32.ReadProcessMemory(self.h, ctypes.c_void_p(addr), buf, size, ctypes.byref(got))
        if not ok:
            return None
        return buf.raw[:got.value]

    def u64(self, addr):
        b = self.read(addr, 8)
        return struct.unpack("<Q", b)[0] if b and len(b) == 8 else None

    def u32(self, addr):
        b = self.read(addr, 4)
        return struct.unpack("<I", b)[0] if b and len(b) == 4 else None

    def i32(self, addr):
        b = self.read(addr, 4)
        return struct.unpack("<i", b)[0] if b and len(b) == 4 else None

    def f32(self, addr):
        b = self.read(addr, 4)
        return struct.unpack("<f", b)[0] if b and len(b) == 4 else None

    def cstr(self, addr, maxlen=64):
        b = self.read(addr, maxlen)
        if not b:
            return None
        i = b.find(b"\0")
        if i >= 0:
            b = b[:i]
        try:
            return b.decode("utf-8")
        except UnicodeDecodeError:
            return b.decode("latin-1")

    def find(self, needle, max_hits=50, start=None, end=None, align=1):
        hits = []
        for base, size, prot, typ in self.regions_list():
            if start is not None and base + size <= start:
                continue
            if end is not None and base >= end:
                continue
            data = self.read(base, size)
            if not data:
                continue
            off = 0
            while True:
                i = data.find(needle, off)
                if i < 0:
                    break
                a = base + i
                if a % align == 0:
                    hits.append(a)
                    if len(hits) >= max_hits:
                        return hits
                off = i + 1
        return hits

    def find_u64(self, value, **kw):
        return self.find(struct.pack("<Q", value), **kw)

    def modules(self):
        """Return list of (name, base, size) using the PEB loader list."""
        import ctypes.wintypes
        psapi = ctypes.WinDLL("psapi", use_last_error=True)
        n = 1024
        arr = (ctypes.c_void_p * n)()
        needed = wt.DWORD(0)
        if not psapi.EnumProcessModulesEx(self.h, arr, ctypes.sizeof(arr), ctypes.byref(needed), 3):
            raise ctypes.WinError(ctypes.get_last_error())
        out = []
        for i in range(needed.value // ctypes.sizeof(ctypes.c_void_p)):
            base = arr[i]
            mi = MODULEINFO()
            psapi.GetModuleInformation(self.h, ctypes.c_void_p(base), ctypes.byref(mi), ctypes.sizeof(mi))
            buf = ctypes.create_unicode_buffer(260)
            psapi.GetModuleBaseNameW(self.h, ctypes.c_void_p(base), buf, 260)
            out.append((buf.value, base, mi.SizeOfImage))
        return out

    def module_base(self, name="Wow.exe"):
        for n, base, size in self.modules():
            if n.lower() == name.lower():
                return base, size
        return None, None


if __name__ == "__main__":
    m = WowMem()
    cmd = sys.argv[1] if len(sys.argv) > 1 else "pid"
    if cmd == "pid":
        print("pid", m.pid)
    elif cmd == "modules":
        for n, b, s in m.modules():
            print(f"{n:30s} {b:#x} {s:#x}")
    elif cmd == "find":
        needle = bytes.fromhex(sys.argv[2])
        maxh = 50
        if "--max" in sys.argv:
            maxh = int(sys.argv[sys.argv.index("--max") + 1])
        hits = m.find(needle, max_hits=maxh)
        print(f"{len(hits)} hits")
        for h in hits:
            print(f"  {h:#x}")
    elif cmd == "read":
        addr = int(sys.argv[2], 16)
        size = int(sys.argv[3])
        print(m.read(addr, size).hex(" "))
    elif cmd == "dump":
        addr = int(sys.argv[2], 16)
        size = int(sys.argv[3])
        data = m.read(addr, size)
        for i in range(0, len(data), 16):
            chunk = data[i:i + 16]
            print(f"{addr + i:016x}  {chunk.hex(' '):48s} {''.join(chr(c) if 32 <= c < 127 else '.' for c in chunk)}")
