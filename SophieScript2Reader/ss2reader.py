"""SophieScript2 reader / rotation engine (path 3).

Reads the addon's beacon (secret numbers) out of Wow.exe memory with
ReadProcessMemory -- no injection, no hooks, no writes -- and presses the key
for the chosen trigger with SendInput (real scancodes, jittered timing, only
while Wow.exe is the foreground window).

Usage:
    python ss2reader.py            # run the rotation
    python ss2reader.py --dry      # print decisions, send nothing
    python ss2reader.py --once     # print the beacon values once
    python ss2reader.py --time 20  # run for 20 seconds
    python ss2reader.py --no-update
    python ss2reader.py --push none   # no HTTP status push (default: VRQUEEN:8765)

On start it self-updates from GitHub (update.py) and then publishes its state
to status.json and to the status collector (monitor.py).
"""
import ctypes
import ctypes.wintypes as wt
import os
import random
import struct
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from wowmem import WowMem, find_pid  # noqa: E402

# ── beacon ──────────────────────────────────────────────────────────────────
NP = 5             # nameplates reported
AURAS_TARGET = 6
AURAS_NP = 2
AURAS_PLAYER = 8
NAME_CHANNELS = 8  # 3 bytes per channel -> 24-byte names

# Must match Beacon.lua's channel order exactly.
CHANNELS = [
    "health", "healthMax", "power", "powerMax",
    "targetHealth", "targetHealthMax", "enemyCount", "inCombat",
    "targetExists", "calibrate", "dead", "targetIsEnemy",
    "nameplateCount", "petCount", "mask",
    "targetAuraCount",
]
CHANNELS += [f"targetAura{i}" for i in range(1, AURAS_TARGET + 1)]
CHANNELS += [f"targetName{i}" for i in range(1, NAME_CHANNELS + 1)]
for _i in range(1, NP + 1):
    CHANNELS.append(f"np{_i}_health")
for _i in range(1, NP + 1):
    CHANNELS.append(f"np{_i}_healthMax")
for _i in range(1, NP + 1):
    CHANNELS.append(f"np{_i}_inRange")
for _i in range(1, NP + 1):
    CHANNELS.append(f"np{_i}_auraCount")
for _i in range(1, NP + 1):
    CHANNELS.append(f"np{_i}_aura1")
for _i in range(1, NP + 1):
    CHANNELS.append(f"np{_i}_aura2")
for _i in range(1, NP + 1):
    for _j in range(1, NAME_CHANNELS + 1):
        CHANNELS.append(f"np{_i}_name{_j}")
for _i in range(1, NP + 1):
    CHANNELS.append(f"np{_i}_isEnemy")
CHANNELS.append("playerAuraCount")
CHANNELS += [f"playerAura{i}" for i in range(1, AURAS_PLAYER + 1)]
CHANNELS.append("enabled")   # rotation on/off, toggled by the ` binding
# the key code the reader should press for each entry (0 = unknown: the
# addon could not read a binding, fall back to KEYS below).  Codes are defined
# by the shared table in the addon's Bridge.lua.  The rotation itself is
# edited in game (rotation editor), so N_TRIGGERS is the fixed capacity of a
# rotation (Rotation.MAX in the addon).
N_TRIGGERS = 24
CHANNELS += [f"key{i}" for i in range(1, N_TRIGGERS + 1)]
# cooldowns: GetTime() when read, plus startTime and duration per entry
# (secret in combat, so the reader computes remaining = start + dur - now)
CHANNELS.append("cdNow")
CHANNELS += [f"cdStart{i}" for i in range(1, N_TRIGGERS + 1)]
CHANNELS += [f"cdDur{i}" for i in range(1, N_TRIGGERS + 1)]
# per-entry conditions that need the secret numbers (health %, rage):
# 0 = no such condition, else the threshold
CHANNELS += [f"hpBelow{i}" for i in range(1, N_TRIGGERS + 1)]
CHANNELS += [f"hpAbove{i}" for i in range(1, N_TRIGGERS + 1)]
CHANNELS += [f"rageAtLeast{i}" for i in range(1, N_TRIGGERS + 1)]
CHANNELS += [f"rageBelow{i}" for i in range(1, N_TRIGGERS + 1)]
# spell ID of each entry (0 = item or plain key entry); used for names
CHANNELS += [f"spell{i}" for i in range(1, N_TRIGGERS + 1)]
# diagnostics: the spell ID the entry's aura condition names (0 = none) and
# whether the player has that aura right now (addon-side check)
CHANNELS += [f"auraId{i}" for i in range(1, N_TRIGGERS + 1)]
CHANNELS += [f"hasAura{i}" for i in range(1, N_TRIGGERS + 1)]
# 1 while the player is typing in a chat window: hold every key so presses
# don't land in the chat text
CHANNELS.append("chatActive")
# "aura expires within N seconds" per entry: auraSoon = N (0 = no such
# condition), auraHas = 1 while the aura is on the player, auraExpire = its
# expirationTime on the GetTime() clock (0 = permanent / unknown)
CHANNELS += [f"auraSoon{i}" for i in range(1, N_TRIGGERS + 1)]
CHANNELS += [f"auraExpire{i}" for i in range(1, N_TRIGGERS + 1)]
CHANNELS += [f"auraHas{i}" for i in range(1, N_TRIGGERS + 1)]
# 1 while the game says entry i is on cooldown (C_Spell.GetSpellCooldown's
# isActive, a plain boolean): lets the reader tell a cooldown RESET from a
# cooldown still running (see track_cooldowns)
CHANNELS += [f"cdActive{i}" for i in range(1, N_TRIGGERS + 1)]

MAGIC = 123456000
STEP = 8


def magic_for(index):
    return float(MAGIC + (index - 1) * STEP)


# The magic floats step by 8, which is one float32 ULP at this magnitude, so
# the top three bytes of the little-endian float are shared by a run of 192
# consecutive channels (0x4ceb7940 .. 0x4ceb79ff).  Channels past 192 roll
# into the next byte, so build one 3-byte suffix per run and search for all
# of them in one pass over memory.
MAGIC_SUFFIXES = []
for _i in range(1, len(CHANNELS) + 1):
    _s = struct.pack('<f', magic_for(_i))[1:4]
    if _s not in MAGIC_SUFFIXES:
        MAGIC_SUFFIXES.append(_s)
MAGIC_SUFFIX = MAGIC_SUFFIXES[0]

# What the reader is doing with the beacon, published in every status so the
# remote panel can show it.  state: starting | ok | scanning | stale | lost
SCAN_INFO = {"state": "starting", "found": 0, "total": len(CHANNELS),
             "anchor_ok": False, "hits": 0, "last_secs": None,
             "rescans": 0, "clock": None}


def decode_name(vals, prefix):
    """Rebuild a name from NAME_CHANNELS packed 3-bytes-per-channel values."""
    raw = bytearray()
    for j in range(1, NAME_CHANNELS + 1):
        v = vals.get(f"{prefix}{j}")
        if v is None:
            break
        n = int(round(v))
        raw += bytes((n & 0xFF, (n >> 8) & 0xFF, (n >> 16) & 0xFF))
    raw = bytes(raw).split(b"\0", 1)[0]
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        return raw.decode("latin-1")


class Beacons:
    """Locates the StatusBar beacon frames in Wow.exe memory.

    One pass over the target's readable memory reads each region once and
    searches it for all 15 magic floats at once (a per-channel pass would
    read 8 GB fifteen times and take ~5 minutes).  Hits are then filtered to
    the ones followed by a sane value float, and the channel addresses are
    the hits nearest the calibrate anchor (the frame whose value reads 777).
    """

    CACHE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "beacon_cache.json")

    def __init__(self, mem):
        self.m = mem
        self.addrs = {}
        self.anchor = None
        if not self._load_cache():
            self.locate()

    def _load_cache(self):
        """Reuse the addresses found by a previous run against the same Wow.exe.

        The full scan reads ~8 GB and takes ~45 s, so it only runs once per
        process.  A cached set is trusted only if the calibrate channel still
        reads 777, which proves the frames are still where we found them.
        """
        import json
        try:
            with open(self.CACHE, "r") as f:
                c = json.load(f)
        except Exception:
            return False
        if c.get("pid") != self.m.pid:
            return False
        addrs = {k: int(v, 16) for k, v in c.get("addrs", {}).items()}
        if "calibrate" not in addrs or len(addrs) != len(CHANNELS):
            return False
        b = self.m.read(addrs["calibrate"] + 4, 4)
        if not b:
            return False
        if abs(struct.unpack("<f", b)[0] - 777.0) > 0.5:
            return False
        self.addrs = addrs
        self.anchor = addrs.get("calibrate")
        self.anchor_ok = True          # calibrate read 777 just now
        self.hits = None               # no scan was run, the cache was used
        self.diag = "from cache"
        return True

    def _save_cache(self):
        import json
        try:
            with open(self.CACHE, "w") as f:
                json.dump({"pid": self.m.pid,
                           "addrs": {k: hex(v) for k, v in self.addrs.items()}}, f)
        except Exception:
            pass

    def _scan_bytes(self, data, base, hits_by_channel, seen):
        """Find every magic float in one read chunk and record its channel."""
        nch = len(CHANNELS)
        for suffix in MAGIC_SUFFIXES:
            off = 0
            while True:
                i = data.find(suffix, off)
                if i < 0:
                    break
                off = i + 1
                if i < 1:
                    continue
                faddr = base + i - 1
                if faddr & 3:
                    continue  # floats are 4-byte aligned
                if faddr in seen:
                    continue
                v = struct.unpack('<f', data[i - 1:i + 3])[0]
                idx = int(round((v - MAGIC) / STEP)) + 1
                if not (1 <= idx <= nch) or magic_for(idx) != v:
                    continue
                name = CHANNELS[idx - 1]
                if len(hits_by_channel[name]) >= 64:
                    continue
                val = struct.unpack('<f', data[i + 3:i + 7])[0] \
                    if i + 7 <= len(data) else None
                if val is None:
                    b = self.m.read(faddr + 4, 4)
                    val = struct.unpack('<f', b)[0] if b and len(b) == 4 else None
                if val is None or val != val or not (-1.0 <= val <= 1e7):
                    continue
                seen.add(faddr)
                hits_by_channel[name].append((faddr, val))

    def _scan_region(self, base, size, hits_by_channel, seen, stats):
        """Read one region in chunks, retrying smaller pieces when a read
        fails (a single failed 16 MB read would otherwise lose every channel
        that lives in that region).  Chunks overlap by 8 bytes so a magic
        float straddling a boundary is still found."""
        OVER = 8
        pos = 0
        step = 16 * 1024 * 1024
        while pos < size:
            n = min(step, size - pos)
            # overlap into the next chunk only when the next chunk is inside
            # this region: reading past the region end fails the whole read
            want = n if pos + n >= size else n + OVER
            data = self.m.read(base + pos, want)
            if data and len(data) >= n:
                self._scan_bytes(data, base + pos, hits_by_channel, seen)
                pos += n
                continue
            if step > 64 * 1024:
                step //= 8
                continue
            stats["failed"] += 1
            pos += n
            step = 16 * 1024 * 1024

    def _scan_window(self, center, radius, hits_by_channel, seen, stats):
        """Scan only the part of each region that lies within `radius` of
        `center` -- the fast path used when the beacon frames were rebuilt
        (e.g. /reload) and the new ones sit near the old ones."""
        lo_c, hi_c = center - radius, center + radius
        for base, size, prot, typ in self.m.regions_list():
            lo = max(base, lo_c)
            hi = min(base + size, hi_c)
            if hi > lo:
                self._scan_region(lo, hi - lo, hits_by_channel, seen, stats)

    def _finish_locate(self, hits_by_channel, seen, stats):
        """Turn a scan's hits into channel addresses (nearest the calibrate
        anchor).  Returns True when every channel was found and the anchor
        really reads 777."""
        nch = len(CHANNELS)
        anchor, anchor_ok = None, False
        for h, v in hits_by_channel.get("calibrate", []):
            if abs(v - 777.0) < 0.5:
                anchor, anchor_ok = h, True
                break
        if anchor is None:
            c = hits_by_channel.get("calibrate") or []
            anchor = c[0][0] if c else None
        self.anchor = anchor
        self.addrs = {}
        for name, good in hits_by_channel.items():
            if not good:
                continue
            self.addrs[name] = (good[0][0] if anchor is None
                                else min(good, key=lambda hv: abs(hv[0] - anchor))[0])
        self.missing = [c for c in CHANNELS if c not in self.addrs]
        self.hits = len(seen)
        self.anchor_ok = anchor_ok
        self.diag = (f"hits={len(seen)} found={len(self.addrs)}/{nch} "
                     f"failed_reads={stats['failed']} "
                     f"anchor_ok={anchor_ok}")
        if self.missing:
            self.diag += " missing=" + ",".join(self.missing[:8]) + \
                         ("..." if len(self.missing) > 8 else "")
        self._save_cache()
        return anchor_ok and not self.missing

    def locate(self, near=None):
        """One pass over readable memory: find the 3-byte float suffix that
        every magic value shares, turn each hit into a channel, keep the hits
        whose following float looks like a real value, then pick the hits
        nearest the calibrate anchor (the frame whose value reads 777).

        `near` (an old anchor address) first tries a window around it: after
        a /reload the rebuilt frames are usually allocated close to the old
        ones, which turns a full ~80 s scan into about a second."""
        self.diag = ""
        # re-read the memory map every time: WowMem caches it, and right after
        # WoW starts (or after a reattach) that cached map is only the first
        # few MB of a game that is still loading -- every later rescan then
        # scanned that stale little list and found 2-3 channels out of 308
        # (found 2026-12-25, the night WoW was restarted while the reader ran)
        self.m.regions_list(refresh=True)
        if near:
            hits = {name: [] for name in CHANNELS}
            seen, stats = set(), {"failed": 0}
            self._scan_window(near, 64 * 1024 * 1024, hits, seen, stats)
            if self._finish_locate(hits, seen, stats):
                self.diag = "near " + self.diag
                return self.addrs
        # full scan, split across threads: ReadProcessMemory releases the GIL
        # and the whole readable image is several GB, so this is the part that
        # takes tens of seconds single-threaded
        import concurrent.futures as cf
        regs = sorted(self.m.regions_list(), key=lambda r: -r[1])
        nthreads = max(1, min(8, os.cpu_count() or 2))
        buckets = [[] for _ in range(nthreads)]
        load = [0] * nthreads
        for reg in regs:
            k = load.index(min(load))
            buckets[k].append(reg)
            load[k] += reg[1]

        def work(bucket):
            h = {name: [] for name in CHANNELS}
            s, st = set(), {"failed": 0}
            for base, size, prot, typ in bucket:
                self._scan_region(base, size, h, s, st)
            return h, s, st

        hits_by_channel = {name: [] for name in CHANNELS}
        seen = set()
        stats = {"failed": 0}
        with cf.ThreadPoolExecutor(max_workers=nthreads) as ex:
            for h, s, st in ex.map(work, buckets):
                for name, lst in h.items():
                    hits_by_channel[name].extend(lst)
                seen |= s
                stats["failed"] += st["failed"]
        self._finish_locate(hits_by_channel, seen, stats)
        return self.addrs

    def read(self):
        out = {}
        for name, addr in self.addrs.items():
            b = self.m.read(addr + 4, 4)
            out[name] = struct.unpack('<f', b)[0] if b else None
        return out


# ── SendInput ───────────────────────────────────────────────────────────────
user32 = ctypes.WinDLL("user32", use_last_error=True)
kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

INPUT_KEYBOARD = 1
KEYEVENTF_KEYUP = 0x0002
KEYEVENTF_SCANCODE = 0x0008


class KEYBDINPUT(ctypes.Structure):
    _fields_ = [("wVk", wt.WORD), ("wScan", wt.WORD), ("dwFlags", wt.DWORD),
                ("time", wt.DWORD), ("dwExtraInfo", ctypes.c_void_p)]


class _INPUTUNION(ctypes.Union):
    _fields_ = [("ki", KEYBDINPUT), ("pad", ctypes.c_byte * 32)]


class INPUT(ctypes.Structure):
    _fields_ = [("type", wt.DWORD), ("u", _INPUTUNION)]


SCAN = {
    "F1": 0x3B, "F2": 0x3C, "F3": 0x3D, "F4": 0x3E, "F5": 0x3F, "F6": 0x40,
    "F7": 0x41, "F8": 0x42, "F9": 0x43, "F10": 0x44, "F11": 0x57, "F12": 0x58,
    "Tab": 0x0F, "TAB": 0x0F,
    "1": 0x02, "2": 0x03, "3": 0x04, "4": 0x05, "5": 0x06, "6": 0x07,
    "7": 0x08, "8": 0x09, "9": 0x0A, "0": 0x0B, "-": 0x0C, "=": 0x0D,
    "Q": 0x10, "W": 0x11, "E": 0x12, "R": 0x13, "T": 0x14, "Y": 0x15, "U": 0x16,
    "I": 0x17, "O": 0x18, "P": 0x19, "[": 0x1A, "]": 0x1B,
    "A": 0x1E, "S": 0x1F, "D": 0x20, "F": 0x21, "G": 0x22, "H": 0x23, "J": 0x24,
    "K": 0x25, "L": 0x26, ";": 0x27, "'": 0x28, "`": 0x29, "\\": 0x2B,
    "Z": 0x2C, "X": 0x2D, "C": 0x2E, "V": 0x2F, "B": 0x30, "N": 0x31, "M": 0x32,
    ",": 0x33, ".": 0x34, "/": 0x35, "SPACE": 0x39,
}
SHIFT_SCAN = 0x2A
MOD_SCAN = {"SHIFT": 0x2A, "CTRL": 0x1D, "ALT": 0x38}

# Shared key-code vocabulary (must match Br.KeyIds in the addon's Bridge.lua):
# code = base * 8 + mods, mods: 1 SHIFT, 2 CTRL, 4 ALT.
KEY_NAMES = {
    1: "1", 2: "2", 3: "3", 4: "4", 5: "5", 6: "6", 7: "7", 8: "8", 9: "9", 10: "0",
    11: "-", 12: "=",
    13: "F1", 14: "F2", 15: "F3", 16: "F4", 17: "F5", 18: "F6",
    19: "F7", 20: "F8", 21: "F9", 22: "F10", 23: "F11", 24: "F12",
    25: "A", 26: "B", 27: "C", 28: "D", 29: "E", 30: "F", 31: "G", 32: "H", 33: "I",
    34: "J", 35: "K", 36: "L", 37: "M", 38: "N", 39: "O", 40: "P", 41: "Q", 42: "R",
    43: "S", 44: "T", 45: "U", 46: "V", 47: "W", 48: "X", 49: "Y", 50: "Z",
    51: ";", 52: "'", 53: ",", 54: ".", 55: "/", 56: "\\", 57: "[", 58: "]", 59: "`",
    60: "SPACE", 61: "TAB",
}


def key_name_from_code(code):
    """Key code from beacon channel keyN -> 'SHIFT-F3' etc., or None."""
    if code is None:
        return None
    try:
        c = int(round(float(code)))
    except (TypeError, ValueError):
        return None
    if c <= 0:
        return None
    base, mod = c // 8, c % 8
    name = KEY_NAMES.get(base)
    if not name:
        return None
    parts = []
    if mod & 4:
        parts.append("ALT")
    if mod & 2:
        parts.append("CTRL")
    if mod & 1:
        parts.append("SHIFT")
    parts.append(name)
    return "-".join(parts)


def _key_event(scancode, up=False):
    inp = INPUT()
    inp.type = INPUT_KEYBOARD
    inp.u.ki = KEYBDINPUT(0, scancode, KEYEVENTF_SCANCODE | (KEYEVENTF_KEYUP if up else 0), 0, None)
    return inp


def send_key(key):
    """Press a key given in WoW binding notation ('F7', 'SHIFT-F3', 'CTRL-1', 'TAB')."""
    if not key:
        return False
    mods = []
    rest = key.upper()
    changed = True
    while changed:
        changed = False
        for pre in ("SHIFT-", "CTRL-", "ALT-"):
            if rest.startswith(pre):
                mods.append(pre[:-1])
                rest = rest[len(pre):]
                changed = True
                break
    sc = SCAN.get(rest)
    if sc is None:
        sc = SCAN.get(key)
    if sc is None:
        return False
    events = []
    for m in mods:
        events.append(_key_event(MOD_SCAN[m]))
    events.append(_key_event(sc))
    events.append(_key_event(sc, up=True))
    for m in reversed(mods):
        events.append(_key_event(MOD_SCAN[m], up=True))
    arr = (INPUT * len(events))(*events)
    user32.SendInput(len(events), ctypes.byref(arr), ctypes.sizeof(INPUT))
    return True


_fg_cache = [0.0, False]


def wow_foreground_cached(ttl=1.0):
    now = time.time()
    if now - _fg_cache[0] > ttl:
        _fg_cache[1] = wow_foreground()
        _fg_cache[0] = now
    return _fg_cache[1]


def wow_foreground():
    hwnd = user32.GetForegroundWindow()
    if not hwnd:
        return False
    pid = wt.DWORD(0)
    user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
    try:
        out = os.popen(f'tasklist /FI "PID eq {pid.value}" /FO CSV /NH').read()
    except Exception:
        return False
    return "wow.exe" in out.lower()


# ── rotation ────────────────────────────────────────────────────────────────
# The rotation itself is edited in game (rotation editor) and reaches us
# through the beacon: entry i is eligible when bit i-1 of `mask` is set (the
# addon's plain conditions all passed), its cooldown is over, and the
# secret-number conditions below pass.  KEYS is only the fallback when the
# addon could not read or bind a key for an entry.
# F1..F4 (plain and SHIFT-) are banned: global.ahk uses them to switch
# computers, so a press would also change machine.  Same order as the
# addon's Bridge.AUTO_KEYS.
KEYS = ["F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
        "SHIFT-F5", "SHIFT-F6", "SHIFT-F7", "SHIFT-F8", "SHIFT-F9", "SHIFT-F10",
        "SHIFT-F11", "SHIFT-F12",
        "SHIFT-1", "SHIFT-2", "SHIFT-3", "SHIFT-4", "SHIFT-5", "SHIFT-6",
        "SHIFT-7", "SHIFT-8"]
BANNED_KEYS = {"F1", "F2", "F3", "F4", "SHIFT-F1", "SHIFT-F2", "SHIFT-F3", "SHIFT-F4"}

# Names for the entries' spell IDs (the addon publishes spell1..spell24), so
# the log and the status page can say what is being pressed.
SPELL_NAMES = {
    23922: "Shield Slam", 6343: "Thunder Clap", 6572: "Revenge", 2565: "Shield Block",
    190456: "Ignore Pain", 355: "Taunt", 6552: "Pummel", 100: "Charge",
    163201: "Execute", 1464: "Slam", 57755: "Heroic Throw", 384110: "Wrecking Throw",
    6673: "Battle Shout", 1160: "Demoralizing Shout", 23920: "Spell Reflection",
    871: "Shield Wall", 12975: "Last Stand", 97462: "Rallying Cry", 107574: "Avatar",
    46968: "Shockwave", 107570: "Storm Bolt", 384318: "Thunderous Roar",
    228920: "Ravager", 1161: "Challenging Shout", 202168: "Impending Victory",
    34428: "Victory Rush", 386208: "Defensive Stance", 385952: "Shield Charge",
}

# Entries without a spell (a plain key press like Acquire Target's Tab) are
# throttled so they cannot spam the key.
KEY_ENTRY_INTERVAL = 1.5


def entry_name(state, i):
    sid = int(round(state.get(f"spell{i}") or 0))
    if sid:
        return SPELL_NAMES.get(sid, f"spell {sid}")
    return f"entry {i}"


def entry_lock(state, i):
    """Lockout key for an entry: the spell ID when it has one (so a rotation
    listing the same spell twice shares one lockout), else the entry index."""
    sid = int(round(state.get(f"spell{i}") or 0))
    return f"spell{sid}" if sid else f"entry{i}"


# After a press the addon needs up to its 0.1 s tick (plus the reader's poll)
# to publish the new cooldown / GCD.  Without this lockout the reader pressed
# the same spell again 0.12 s later, before the beacon showed the cooldown,
# and the game answered "not ready yet".
PRESS_LOCKOUT = 0.4


def _hp_pct(s):
    if not s.get("healthMax"):
        return None
    return 100.0 * s["health"] / s["healthMax"]


def _mp_pct(s):
    if not s.get("powerMax"):
        return None
    return 100.0 * s["power"] / s["powerMax"]


def reader_conditions_ok(state, i):
    """The conditions the addon cannot check itself (secret numbers):
    health % below/above, rage at least/below."""
    hb = state.get(f"hpBelow{i}") or 0
    ha = state.get(f"hpAbove{i}") or 0
    if hb > 0 or ha > 0:
        hp = _hp_pct(state)
        if hp is None:
            return False
        if hb > 0 and hp >= hb:
            return False
        if ha > 0 and hp <= ha:
            return False
    ra = state.get(f"rageAtLeast{i}") or 0
    rb = state.get(f"rageBelow{i}") or 0
    if ra > 0 or rb > 0:
        power = state.get("power") or 0
        if ra > 0 and power < ra:
            return False
        if rb > 0 and power >= rb:
            return False
    soon = state.get(f"auraSoon{i}") or 0
    if soon > 0:
        has = state.get(f"auraHas{i}") or 0
        if has >= 0.5:
            # the aura is up: only allow it to be refreshed when it has
            # `soon` seconds or less left.  A permanent aura (expire 0) or
            # an unreadable clock fails the check.
            exp = state.get(f"auraExpire{i}") or 0
            now = state.get("cdNow") or 0
            if exp <= 0 or not now:
                return False
            if (exp - now) > soon:
                return False
        # no aura at all counts as "about to expire": (re)apply it now
    return True


# entry index -> (startTime, expiry) for the cooldown we believe is running.
# C_Spell.GetSpellCooldown reports the spell's own cooldown (startTime = the
# cast, duration = the real cooldown, 8.1 s for Shield Slam) -- but while the
# spell sits on the global cooldown it instead reports the GCD (duration
# 1.35 s, startTime = the most recent cast of anything), and it can flip
# between the two for the same startTime.  Using the raw numbers let the GCD
# sample replace the real cooldown and remaining fall under 0.2 s ~1.15 s
# after a cast, so the reader pressed Shield Slam again and again while its
# real cooldown still had seconds to run.  So:
#   * a GCD-length sample never shrinks a cooldown that is still running
#     (it can only extend it when the GCD itself starts later);
#   * a real-cooldown sample with the same startTime keeps the furthest
#     expiry; a new startTime is a new cast and replaces it.
CD_EXPIRY = {}
CD_START_TOL = 0.05
GCD_MAX = 1.6      # a reported duration at or below this is the GCD, not a cooldown
# Entry -> first time a "no cooldown at all" (0/0) sample was seen while a
# remembered cooldown is still in the future.  See the reset note below.
ZERO_SINCE = {}
ZERO_RESET_SECS = 0.12


def track_cooldowns(state):
    """Fold a beacon snapshot into CD_EXPIRY (call after every read).

    A cooldown can be RESET by the game (Shield Slam's proc): the game then
    reports no cooldown at all (startTime 0, duration 0, isActive false).
    Keeping the remembered expiry through that is what made the reader skip
    Shield Slam after a reset and press the next entry (Thunder Clap) for the
    rest of the old cooldown.  So a 0/0 sample now clears the remembered
    cooldown once the game either says isActive = false (cdActive channel) or
    keeps saying 0/0 for ZERO_RESET_SECS -- a single odd sample is ignored.
    """
    now = state.get("cdNow") or 0
    for i in range(1, N_TRIGGERS + 1):
        st = state.get(f"cdStart{i}") or 0
        du = state.get(f"cdDur{i}") or 0
        act = state.get(f"cdActive{i}")
        exp = (st + du) if (st > 0 and du > 0) else 0.0
        prev = CD_EXPIRY.get(i)
        if exp > 0:
            ZERO_SINCE.pop(i, None)
            if du <= GCD_MAX:
                running = prev[1] if (prev and now and prev[1] > now) else 0.0
                if running >= exp:
                    CD_EXPIRY[i] = (prev[0], running)   # keep the real cooldown
                else:
                    CD_EXPIRY[i] = (st, exp)
            elif prev and abs(st - prev[0]) <= CD_START_TOL:
                CD_EXPIRY[i] = (prev[0], max(exp, prev[1]))
            else:
                CD_EXPIRY[i] = (st, exp)
        elif prev:
            if not (now and now < prev[1]):
                CD_EXPIRY.pop(i, None)           # gone, and not still running
                ZERO_SINCE.pop(i, None)
            elif act is not None and act < 0.5:
                CD_EXPIRY.pop(i, None)           # the game says: ready (reset)
                ZERO_SINCE.pop(i, None)
            else:
                t0 = ZERO_SINCE.get(i)
                if t0 is None:
                    ZERO_SINCE[i] = now
                elif now - t0 >= ZERO_RESET_SECS:
                    CD_EXPIRY.pop(i, None)       # ready for a while: a reset
                    ZERO_SINCE.pop(i, None)
        else:
            ZERO_SINCE.pop(i, None)


def cooldown_remaining(state, i):
    """Seconds left on entry i's cooldown (0 when ready / unknown)."""
    now = state.get("cdNow") or 0
    if not now:
        return 0.0
    tr = CD_EXPIRY.get(i)
    if tr:
        return max(0.0, tr[1] - now)
    st = state.get(f"cdStart{i}") or 0
    du = state.get(f"cdDur{i}") or 0
    if du <= 0.5 or st <= 0:
        return 0.0
    return max(0.0, st + du - now)


def chat_active(state):
    """True while the player is typing in a chat window (addon channel)."""
    v = state.get("chatActive")
    return v is not None and v >= 0.5


def choose(state):
    """Return (index, name, key) of the entry to press, or (0, None, None)."""
    if state.get("enabled") is not None and state["enabled"] < 0.5:
        return 0, None, None          # toggled off with ` in game
    mask = int(round(state.get("mask") or 0))
    if not mask:
        return 0, None, None
    cd_now = state.get("cdNow") or 0
    for i in range(1, N_TRIGGERS + 1):
        if not (mask & (1 << (i - 1))):
            continue
        if cd_now and cooldown_remaining(state, i) > 0.2:
            continue          # IsSpellUsable ignores cooldowns; we do not
        if not reader_conditions_ok(state, i):
            continue
        # the key the addon read from the player's real bindings wins
        key = key_name_from_code(state.get(f"key{i}")) or KEYS[i - 1]
        return i, entry_name(state, i), key
    return 0, None, None


def describe(vals):
    """Human-readable dump of a beacon snapshot (names and auras decoded)."""
    def n(k, d=0):
        v = vals.get(k)
        return d if v is None else int(round(v))

    lines = []
    lines.append(f"player   hp={n('health')}/{n('healthMax')} "
                 f"({_hp_pct(vals) or 0:.0f}%) rage={n('power')}/{n('powerMax')} "
                 f"combat={n('inCombat')} dead={n('dead')} enabled={n('enabled')} "
                 f"calibrate={vals.get('calibrate')}")
    tn = decode_name(vals, "targetName")
    ta = [n(f"targetAura{i}") for i in range(1, AURAS_TARGET + 1)]
    lines.append(f"target   exists={n('targetExists')} enemy={n('targetIsEnemy')} "
                 f"hp={n('targetHealth')}/{n('targetHealthMax')} name={tn!r} "
                 f"auras({n('targetAuraCount')})={[a for a in ta if a]}")
    pa = [n(f"playerAura{i}") for i in range(1, AURAS_PLAYER + 1)]
    lines.append(f"auras    player({n('playerAuraCount')})={[a for a in pa if a]}")
    lines.append(f"plates   total={n('nameplateCount')} attackable={n('enemyCount')} "
                 f"in_melee_range={n('petCount')}")
    for i in range(1, NP + 1):
        if not n(f"np{i}_healthMax") and not n(f"np{i}_inRange"):
            continue
        nm = decode_name(vals, f"np{i}_name")
        au = [n(f"np{i}_aura1"), n(f"np{i}_aura2")]
        lines.append(f"  np{i}    name={nm!r} enemy={n(f'np{i}_isEnemy')} "
                     f"hp={n(f'np{i}_health')}/{n(f'np{i}_healthMax')} "
                     f"range={n(f'np{i}_inRange')} "
                     f"auras({n(f'np{i}_auraCount')})={[a for a in au if a]}")
    lines.append(f"mask     {n('mask')} ({n('mask'):024b})")
    keys = []
    for i in range(1, N_TRIGGERS + 1):
        k = key_name_from_code(vals.get(f"key{i}"))
        sid = n(f"spell{i}")
        if k or sid:
            keys.append(f"{i}:{entry_name(vals, i)}={k or '-'}")
    lines.append("entries  " + (" ".join(keys) if keys else "(none)"))
    cds = []
    for i in range(1, N_TRIGGERS + 1):
        rem = cooldown_remaining(vals, i)
        if rem > 0.2:
            cds.append(f"{i}:{rem:.1f}s")
    lines.append("cooldown " + (" ".join(cds) if cds else "(none)"))
    conds = []
    for i in range(1, N_TRIGGERS + 1):
        parts = []
        for k, label in (("hpBelow", "hp<"), ("hpAbove", "hp>"),
                         ("rageAtLeast", "rage>="), ("rageBelow", "rage<")):
            v = n(f"{k}{i}")
            if v:
                parts.append(f"{label}{v}")
        if n(f"auraSoon{i}"):
            rem = ""
            if n(f"auraHas{i}"):
                rem = "has,%.1fs left" % ((vals.get(f"auraExpire{i}") or 0) - (vals.get("cdNow") or 0))
            else:
                rem = "missing"
            parts.append(f"aura<={n(f'auraSoon{i}')}({rem})")
        if n(f"auraId{i}"):
            parts.append(f"aura#{n(f'auraId{i}')}={'has' if n(f'hasAura{i}') else 'no'}")
        if parts:
            conds.append(f"{i}:{','.join(parts)}")
    lines.append("cond     " + (" ".join(conds) if conds else "(none)"))
    return "\n".join(lines)


def arg(args, name, default=None):
    if name in args:
        i = args.index(name)
        if i + 1 < len(args):
            return args[i + 1]
    return default


def snapshot(state, chosen, presses, last_press):
    """Compact JSON-able picture of the beacon + decision (for status.json)."""
    def n(k):
        v = state.get(k)
        return 0 if v is None else int(round(v))
    plates = []
    for i in range(1, NP + 1):
        if not n(f"np{i}_healthMax") and not n(f"np{i}_inRange"):
            continue
        plates.append({
            "name": decode_name(state, f"np{i}_name"),
            "enemy": n(f"np{i}_isEnemy"), "hp": n(f"np{i}_health"),
            "hpMax": n(f"np{i}_healthMax"), "inRange": n(f"np{i}_inRange"),
            "auras": [a for a in (n(f"np{i}_aura1"), n(f"np{i}_aura2")) if a],
        })
    return {
        "enabled": n("enabled"), "inCombat": n("inCombat"), "dead": n("dead"),
        "hp": n("health"), "hpMax": n("healthMax"),
        "rage": n("power"), "rageMax": n("powerMax"),
        "target": {
            "exists": n("targetExists"), "enemy": n("targetIsEnemy"),
            "name": decode_name(state, "targetName"),
            "hp": n("targetHealth"), "hpMax": n("targetHealthMax"),
            "auras": [a for a in (n(f"targetAura{i}") for i in range(1, AURAS_TARGET + 1)) if a],
        },
        "playerAuras": [a for a in (n(f"playerAura{i}") for i in range(1, AURAS_PLAYER + 1)) if a],
        "playerAuraCount": n("playerAuraCount"), "targetAuraCount": n("targetAuraCount"),
        # the spell each rotation entry casts (0 for items / plain key entries)
        "spells": {str(i): int(round(state.get(f"spell{i}") or 0))
                   for i in range(1, N_TRIGGERS + 1) if n(f"spell{i}")},
        # diagnostics: the aura each entry's aura condition names, and whether
        # the player has it right now
        "auraIds": {str(i): int(round(state.get(f"auraId{i}") or 0))
                    for i in range(1, N_TRIGGERS + 1) if n(f"auraId{i}")},
        "hasAuras": [i for i in range(1, N_TRIGGERS + 1) if n(f"hasAura{i}")],
        # entries whose addon-side conditions pass right now (mask bits)
        "eligible": [i for i in range(1, N_TRIGGERS + 1)
                     if n("mask") & (1 << (i - 1))],
        "enemyCount": n("enemyCount"), "nameplateCount": n("nameplateCount"),
        "petCount": n("petCount"), "mask": n("mask"),
        "plates": plates,
        "chosen": {"index": chosen[0], "name": chosen[1], "key": chosen[2]} if chosen[0] else None,
        "presses": presses, "lastPress": last_press,
        "keys": {str(i): (key_name_from_code(state.get(f"key{i}")) or "")
                 for i in range(1, N_TRIGGERS + 1)},
        "cooldowns": {str(i): round(cooldown_remaining(state, i), 1)
                      for i in range(1, N_TRIGGERS + 1)
                      if cooldown_remaining(state, i) > 0.2},
        # entries the game currently reports as on cooldown (isActive)
        "cdActive": [i for i in range(1, N_TRIGGERS + 1) if n(f"cdActive{i}")],
        # reader-side conditions per entry (health / rage thresholds, aura expiry)
        "condRaw": {str(i): {"hpBelow": n(f"hpBelow{i}"), "hpAbove": n(f"hpAbove{i}"),
                             "rageAtLeast": n(f"rageAtLeast{i}"), "rageBelow": n(f"rageBelow{i}"),
                             "auraSoon": n(f"auraSoon{i}"), "auraHas": n(f"auraHas{i}"),
                             "auraLeft": round((state.get(f"auraExpire{i}") or 0) - (state.get("cdNow") or 0), 2)
                                         if n(f"auraHas{i}") else None}
                    for i in range(1, N_TRIGGERS + 1)
                    if n(f"hpBelow{i}") or n(f"hpAbove{i}") or n(f"rageAtLeast{i}") or n(f"rageBelow{i}")
                    or n(f"auraSoon{i}")},
        # raw cooldown channels, for debugging secret values in combat
        "cdNow": round(state.get("cdNow") or 0, 2),
        "cdRaw": {str(i): [round(state.get(f"cdStart{i}") or 0, 2),
                           round(state.get(f"cdDur{i}") or 0, 2)]
                  for i in range(1, N_TRIGGERS + 1)
                  if (state.get(f"cdStart{i}") or 0) or (state.get(f"cdDur{i}") or 0)},
        "foreground": bool(wow_foreground_cached()),
        "chat": n("chatActive"),
        # beacon scan state: starting | ok | scanning | stale | lost
        "scan": dict(SCAN_INFO),
    }


UPDATE_CHECK_SECS = 60      # how often a running reader looks for new code


def restart_self(args):
    """Re-exec this script so freshly downloaded code takes effect at once."""
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ss2reader.py")
    print("restarting with the new code ...")
    sys.stdout.flush()
    os.execv(sys.executable, [sys.executable, script] + list(args))


def main():
    args = sys.argv[1:]
    dry = "--dry" in args
    once = "--once" in args
    do_update = "--no-update" not in args
    push_url = arg(args, "--push")

    upd_msg = ""
    if do_update:
        try:
            import update as upd
            n = upd.update(verbose=True)
            upd_msg = f"update: {n} file(s) changed"
            if n and n > 0 and not once:
                # the new files are on disk but this process is still the old
                # code: restart now so the update applies immediately
                restart_self(args)
        except Exception as e:
            upd_msg = f"update skipped: {e!r}"
            print("update skipped:", e)

    import monitor
    mon = monitor.Monitor(push_url=push_url)
    mon.log(f"--- start (pid {os.getpid()}) args={' '.join(args)} ---")
    if upd_msg:
        mon.log(upd_msg)

    # Wait for Wow.exe instead of dying if the game is not up yet (or restarted).
    waited = False
    while True:
        try:
            mem = WowMem()
            t_first = time.time()
            bc = Beacons(mem)
            break
        except Exception as e:
            if not waited:
                waited = True
                print("waiting for Wow.exe ...", repr(e))
                mon.log(f"waiting for Wow.exe: {e!r}")
            time.sleep(2)

    line = f"beacons: {len(bc.addrs)}/{len(CHANNELS)} channels, anchor={hex(bc.anchor) if bc.anchor else None}"
    if getattr(bc, "diag", None):
        line += f" ({bc.diag})"
    print(line)
    mon.log(line + f" wow_pid={mem.pid}")
    if len(bc.addrs) < len(CHANNELS) and getattr(bc, "missing", None):
        tail = bc.missing[-1]
        if tail in ("cdDur20", "cdDur19", "cdDur18", "cdStart20", "cdNow"):
            mon.log("beacons: the game seems to run an older addon build -- /reload in game to load the current one")

    SCAN_INFO.update(state="ok" if len(bc.addrs) == len(CHANNELS) else "lost",
                     found=len(bc.addrs), anchor_ok=bool(getattr(bc, "anchor_ok", False)),
                     hits=getattr(bc, "hits", 0),
                     last_secs=(round(time.time() - t_first, 1)
                                if getattr(bc, "hits", None) is not None else None),
                     clock=time.strftime("%H:%M:%S"))

    if once:
        vals = bc.read()
        track_cooldowns(vals)
        print(describe(vals))
        return

    last = 0.0
    last_trigger = 0
    last_status = 0.0
    last_publish = 0.0
    last_by_name = {}
    last_press_at = {}      # entry_lock -> time of the last press (PRESS_LOCKOUT)
    last_press = None
    presses = 0
    misses = 0
    last_state_key = None
    last_locate = time.time()
    last_update_check = time.time()
    deadline = None
    if "--time" in args:
        deadline = time.time() + float(args[args.index("--time") + 1])
    while True:
        if deadline is not None and time.time() >= deadline:
            break
        try:
            now_scan = time.time()
            state = bc.read()
            track_cooldowns(state)
            cal = state.get("calibrate")
            if cal is not None and abs(cal - 777.0) <= 0.5 and SCAN_INFO["state"] != "ok":
                SCAN_INFO.update(state="ok", found=len(bc.addrs),
                                 clock=time.strftime("%H:%M:%S"))
            if (cal is None or abs(cal - 777.0) > 0.5) and now_scan - last_locate >= 15.0:
                # the beacon moved (e.g. /reload rebuilt the frames): re-scan.
                # rate-limited so a bad scan cannot spin the reader forever.
                last_locate = now_scan
                t_scan = time.time()
                SCAN_INFO.update(state="scanning", clock=time.strftime("%H:%M:%S"),
                                 rescans=SCAN_INFO["rescans"] + 1)
                mon.log(f"rescan: calibrate={cal!r} (was {len(bc.addrs)}/{len(CHANNELS)} channels)")
                # if the game was restarted the old handle points at a dead
                # process: attach to the new Wow.exe before scanning
                try:
                    newpid = find_pid()
                except Exception:
                    newpid = None
                if newpid and newpid != mem.pid:
                    mon.log(f"reattach: Wow.exe restarted (pid {mem.pid} -> {newpid})")
                    try:
                        mem = WowMem(newpid)
                        bc = Beacons(mem)
                        mon.log(f"reattach: {len(bc.addrs)}/{len(CHANNELS)} channels, "
                                f"anchor={hex(bc.anchor) if bc.anchor else None} "
                                f"({getattr(bc, 'diag', '')}) wow_pid={mem.pid}")
                    except Exception as e:
                        mon.log(f"reattach failed: {e!r}")
                else:
                    old_anchor = bc.anchor
                    bc.locate(near=old_anchor)
                    mon.log(f"rescan: {len(bc.addrs)}/{len(CHANNELS)} channels in "
                            f"{time.time() - t_scan:.1f}s, "
                            f"anchor={hex(bc.anchor) if bc.anchor else None} ({getattr(bc, 'diag', '')})")
                SCAN_INFO.update(
                    state="ok" if len(bc.addrs) == len(CHANNELS) else "lost",
                    found=len(bc.addrs), anchor_ok=bool(getattr(bc, "anchor_ok", False)),
                    hits=getattr(bc, "hits", 0),
                    last_secs=round(time.time() - t_scan, 1),
                    clock=time.strftime("%H:%M:%S"))
                state = bc.read()
                track_cooldowns(state)
            elif cal is None or abs(cal - 777.0) > 0.5:
                SCAN_INFO["state"] = "stale"      # bad beacon, rescan waiting
            i, name, key = choose(state)
            now = time.time()
            lock = entry_lock(state, i) if i else None
            if i and now - last_press_at.get(lock, 0) < PRESS_LOCKOUT:
                # just pressed this spell: the beacon has not shown its
                # cooldown / GCD yet, so do not press it again
                i, name, key = 0, None, None
            if i and (state.get(f"spell{i}") or 0) < 0.5 and now - last_by_name.get(i, 0) < KEY_ENTRY_INTERVAL:
                # plain key entry (e.g. Acquire Target = Tab): do not spam it
                i, name, key = 0, None, None
            if dry and now - last_status >= 0.5:
                last_status = now
                print(f"{now % 1000:7.2f} hp={_hp_pct(state):3.0f}% rage={state['power']:3.0f} "
                      f"tgt={state['targetExists']:.0f}/{state['targetIsEnemy']:.0f} "
                      f"enemies={state['enemyCount']:.0f} combat={state['inCombat']:.0f} "
                      f"enabled={state.get('enabled', 0):.0f} "
                      f"mask={int(state['mask']):06d} -> {name or '-'}")
            if i and (now - last) >= 0.12:
                if dry:
                    last = now
                    last_trigger = i
                    last_by_name[i] = now
                    last_press_at[lock] = now
                    print(f"{now % 1000:7.2f} #{i:2d} {name:18s} key={key:9s} "
                          f"hp={_hp_pct(state):.0f}% rage={state['power']:.0f} "
                          f"enemies={state['enemyCount']:.0f} mask={int(state['mask'])}")
                elif wow_foreground() and not chat_active(state):
                    # (chat_active: the player is typing in a chat window, so
                    # the key would land in their text instead of the game)
                    # only book-keeping when the key really goes out: with WoW
                    # in the background the press lockout would otherwise keep
                    # resetting and the reader would show the entry as skipped
                    last = now
                    last_trigger = i
                    last_by_name[i] = now
                    last_press_at[lock] = now
                    time.sleep(random.uniform(0.03, 0.08))
                    send_key(key)
                    presses += 1
                    last_press = {"key": key, "name": name, "clock": time.strftime("%H:%M:%S")}
                    msg = (f"pressed {key:9s} ({name:18s}) tgt={state['targetExists']:.0f} "
                           f"combat={state['inCombat']:.0f} hp={_hp_pct(state):.0f}% "
                           f"rage={state['power']:.0f} enemies={state['enemyCount']:.0f} "
                           f"mask={int(state['mask'])}")
                    print(msg)
                    mon.log(msg)
            # publish state for remote debugging (~4/s)
            if now - last_publish >= 0.25:
                last_publish = now
                snap = snapshot(state, (i, name, key), presses, last_press)
                snap["dry"] = dry
                snap["pid"] = mem.pid
                mon.status(snap)
                key_state = (snap["enabled"], snap["inCombat"], snap["target"]["exists"],
                             snap["enemyCount"], snap["mask"], i)
                if key_state != last_state_key:
                    last_state_key = key_state
                    mon.log(f"state enabled={snap['enabled']} combat={snap['inCombat']} "
                            f"target={snap['target']['name']!r} enemies={snap['enemyCount']} "
                            f"hp={snap['hp']}/{snap['hpMax']} rage={snap['rage']} "
                            f"mask={snap['mask']} -> {name or '-'}")
            # look for new code now and then; restart into it if it changed
            if do_update and now - last_update_check >= UPDATE_CHECK_SECS:
                last_update_check = now
                try:
                    import update as upd
                    n = upd.update(verbose=False)
                    if n and n > 0:
                        mon.log(f"auto-update: {n} file(s) changed; restarting")
                        print(f"auto-update: {n} file(s) changed; restarting")
                        restart_self(args)
                except Exception as e:
                    mon.log(f"auto-update error: {e!r}")
            misses = 0
            time.sleep(0.05)
        except KeyboardInterrupt:
            break
        except Exception as e:  # keep going: Wow.exe may be restarting
            misses += 1
            mon.log(f"error: {e!r}")
            if misses > 20:
                print("lost Wow.exe, waiting...", e)
                time.sleep(2)
                try:
                    mem = WowMem()
                    bc = Beacons(mem)
                    mon.log("reattached")
                except Exception:
                    pass


if __name__ == "__main__":
    import traceback
    try:
        main()
    except KeyboardInterrupt:
        pass
    except BaseException:
        tb = traceback.format_exc()
        print(tb)
        try:
            import monitor
            monitor.Monitor(push_url="none").log("fatal:\n" + tb)
        except Exception:
            pass
        raise
