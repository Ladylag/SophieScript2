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
from wowmem import WowMem  # noqa: E402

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

MAGIC = 123456000
STEP = 8
# Every magic float (MAGIC .. MAGIC + (n-1)*8) is within 64 float32 ULPs of
# MAGIC, so the top three bytes of the little-endian float are identical for
# all channels; one search for that 3-byte suffix finds every channel at once.
MAGIC_SUFFIX = struct.pack('<f', float(MAGIC))[1:4]


def magic_for(index):
    return float(MAGIC + (index - 1) * STEP)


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
        return True

    def _save_cache(self):
        import json
        try:
            with open(self.CACHE, "w") as f:
                json.dump({"pid": self.m.pid,
                           "addrs": {k: hex(v) for k, v in self.addrs.items()}}, f)
        except Exception:
            pass

    def locate(self):
        """One pass over readable memory: find the 3-byte float suffix that
        every magic value shares, turn each hit into a channel, keep the hits
        whose following float looks like a real value, then pick the hits
        nearest the calibrate anchor (the frame whose value reads 777)."""
        m = self.m
        suffix = MAGIC_SUFFIX
        nch = len(CHANNELS)
        hits_by_channel = {name: [] for name in CHANNELS}
        CHUNK = 16 * 1024 * 1024
        for base, size, prot, typ in m.regions_list():
            pos = 0
            while pos < size:
                n = min(CHUNK, size - pos)
                data = m.read(base + pos, n)
                if not data:
                    break
                off = 0
                while True:
                    i = data.find(suffix, off)
                    if i < 0:
                        break
                    off = i + 1
                    if i < 1:
                        continue
                    faddr = base + pos + i - 1
                    if faddr & 3:
                        continue  # floats are 4-byte aligned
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
                        b = m.read(faddr + 4, 4)
                        val = struct.unpack('<f', b)[0] if b else None
                    if val is None or val != val or not (-1.0 <= val <= 1e7):
                        continue
                    hits_by_channel[name].append((faddr, val))
                pos += n
        anchor = None
        for h, v in hits_by_channel.get("calibrate", []):
            if abs(v - 777.0) < 0.5:
                anchor = h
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
        self._save_cache()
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
    "Tab": 0x0F,
}
SHIFT_SCAN = 0x2A


def _key_event(scancode, up=False):
    inp = INPUT()
    inp.type = INPUT_KEYBOARD
    inp.u.ki = KEYBDINPUT(0, scancode, KEYEVENTF_SCANCODE | (KEYEVENTF_KEYUP if up else 0), 0, None)
    return inp


def send_key(key):
    """Press a key given in the addon's binding notation ('F7', 'SHIFT-F3', 'Tab')."""
    shift = False
    if key.startswith("SHIFT-"):
        shift = True
        key = key[len("SHIFT-"):]
    sc = SCAN.get(key)
    if sc is None:
        return False
    events = []
    if shift:
        events.append(_key_event(SHIFT_SCAN))
    events.append(_key_event(sc))
    events.append(_key_event(sc, up=True))
    if shift:
        events.append(_key_event(SHIFT_SCAN, up=True))
    arr = (INPUT * len(events))(*events)
    user32.SendInput(len(events), ctypes.byref(arr), ctypes.sizeof(INPUT))
    return True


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
# Mirror of the addon's Triggers.lua order (1-based index == bit index-1 in
# the mask).  `extra` holds the checks that need the *secret* numbers, which
# the addon cannot evaluate itself.
KEYS = ["F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
        "SHIFT-F1", "SHIFT-F2", "SHIFT-F3", "SHIFT-F4", "SHIFT-F5", "SHIFT-F6",
        "SHIFT-F7", "SHIFT-F8"]


def _hp_pct(s):
    if not s.get("healthMax"):
        return None
    return 100.0 * s["health"] / s["healthMax"]


def _mp_pct(s):
    if not s.get("powerMax"):
        return None
    return 100.0 * s["power"] / s["powerMax"]


def _impending_victory(s):
    hp = _hp_pct(s)
    return hp is not None and hp < 70.0


def _aoe2(s):
    return (s.get("enemyCount") or 0) >= 2


def _aoe1(s):
    return (s.get("enemyCount") or 0) >= 1


# (name, key override or None, extra condition or None)
TRIGGERS = [
    ("Shield Block", None, None),
    ("Ignore Pain", None, None),
    ("Shield Slam", None, None),
    ("Thunder Clap", None, _aoe1),
    ("Revenge", None, _aoe1),
    ("Execute", None, None),
    ("Slam", None, None),
    ("Pummel", None, None),
    ("Thunderous Roar", None, None),
    ("Ravager", None, None),
    ("Avatar", None, None),
    ("Demoralizing Shout", None, None),
    ("Shockwave", None, _aoe2),
    ("Storm Bolt", None, None),
    ("Impending Victory", None, _impending_victory),
    ("Charge", None, None),
    ("Taunt", None, None),
    ("Battle Shout", None, None),
    ("Defensive Stance", None, None),
    ("Acquire Target", "Tab", lambda s: (s.get("targetExists") or 0) < 0.5),
]

# Minimum seconds between two presses of the same trigger (keeps Tab from
# spamming and cycling the target away).
MIN_INTERVAL = {"Acquire Target": 1.5}


def choose(state):
    """Return (index, name, key) of the trigger to press, or (0, None, None)."""
    if state.get("enabled") is not None and state["enabled"] < 0.5:
        return 0, None, None          # toggled off with ` in game
    mask = int(round(state.get("mask") or 0))
    if not mask:
        return 0, None, None
    for i, (name, key_override, extra) in enumerate(TRIGGERS, 1):
        if not (mask & (1 << (i - 1))):
            continue
        if extra is not None and not extra(state):
            continue
        key = key_override or KEYS[i - 1]
        return i, name, key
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
    lines.append(f"mask     {n('mask')} ({n('mask'):020b})")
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
        "enemyCount": n("enemyCount"), "nameplateCount": n("nameplateCount"),
        "petCount": n("petCount"), "mask": n("mask"),
        "plates": plates,
        "chosen": {"index": chosen[0], "name": chosen[1], "key": chosen[2]} if chosen[0] else None,
        "presses": presses, "lastPress": last_press,
    }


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
            bc = Beacons(mem)
            break
        except Exception as e:
            if not waited:
                waited = True
                print("waiting for Wow.exe ...", repr(e))
                mon.log(f"waiting for Wow.exe: {e!r}")
            time.sleep(2)

    line = f"beacons: {len(bc.addrs)}/{len(CHANNELS)} channels, anchor={hex(bc.anchor) if bc.anchor else None}"
    print(line)
    mon.log(line + f" wow_pid={mem.pid}")

    if once:
        vals = bc.read()
        print(describe(vals))
        return

    last = 0.0
    last_trigger = 0
    last_status = 0.0
    last_publish = 0.0
    last_by_name = {}
    last_press = None
    presses = 0
    misses = 0
    last_state_key = None
    deadline = None
    if "--time" in args:
        deadline = time.time() + float(args[args.index("--time") + 1])
    while True:
        if deadline is not None and time.time() >= deadline:
            break
        try:
            state = bc.read()
            if state.get("calibrate") is None or abs(state["calibrate"] - 777.0) > 0.5:
                bc.locate()
                state = bc.read()
            i, name, key = choose(state)
            now = time.time()
            if i and name in MIN_INTERVAL and now - last_by_name.get(name, 0) < MIN_INTERVAL[name]:
                i, name, key = 0, None, None
            if dry and now - last_status >= 0.5:
                last_status = now
                print(f"{now % 1000:7.2f} hp={_hp_pct(state):3.0f}% rage={state['power']:3.0f} "
                      f"tgt={state['targetExists']:.0f}/{state['targetIsEnemy']:.0f} "
                      f"enemies={state['enemyCount']:.0f} combat={state['inCombat']:.0f} "
                      f"enabled={state.get('enabled', 0):.0f} "
                      f"mask={int(state['mask']):06d} -> {name or '-'}")
            if i and (now - last) >= 0.12:
                last = now
                last_trigger = i
                last_by_name[name] = now
                if dry:
                    print(f"{now % 1000:7.2f} #{i:2d} {name:18s} key={key:9s} "
                          f"hp={_hp_pct(state):.0f}% rage={state['power']:.0f} "
                          f"enemies={state['enemyCount']:.0f} mask={int(state['mask'])}")
                elif wow_foreground():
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
