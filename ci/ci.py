"""SophieScript2 CI (runs on VRQUEEN, the dev box).

    python ci.py                 # build check + deploy to this PC's WoW
    python ci.py --push          # ... and commit/push to GitHub
    python ci.py --deploy-pc     # ... and copy to the Gaming PC if reachable
    python ci.py --no-deploy     # checks only

Steps
  1. Read _retail_\\.build.info -> Version -> interface number, rewrite the
     ## Interface: line of SophieScript2.toc.
  2. Lua syntax check of every addon file (lupa through uv), Python syntax
     check of the reader.
  3. Live self-test when Wow.exe is running: locate every beacon channel and
     require calibrate == 777.
  4. Deploy the addon to the local WoW AddOns folder (robocopy).
  5. --deploy-pc: copy addon + reader to the Gaming PC when it answers.
  6. --push: git add/commit/push.
"""
import os
import re
import shutil
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))   # C:\WoWScript
ADDON = os.path.join(ROOT, "SophieScript2")
READER = os.path.join(ROOT, "SophieScript2Reader")
TOOLS = os.path.join(ROOT, "tools")
WOW_LOCAL = r"C:\Program Files (x86)\World of Warcraft\_retail_"
# .build.info sits next to _retail_ (in the World of Warcraft folder)
BUILD_INFO = os.path.join(os.path.dirname(WOW_LOCAL.rstrip("\\")), ".build.info")
PYTHON = sys.executable
UV = os.path.expandvars(r"%LOCALAPPDATA%\Goose\bin\uv.exe")
PC_HOST = "192.168.50.89"
PC_WOW = rf"\\{PC_HOST}\C$\Program Files (x86)\World of Warcraft\_retail_"
PC_READER = rf"\\{PC_HOST}\C$\WoWScript\SophieScript2Reader"

FAILED = []


def log(step, msg):
    print(f"[{step}] {msg}", flush=True)


def fail(step, msg):
    FAILED.append(f"{step}: {msg}")
    print(f"[{step}] FAIL: {msg}", flush=True)


def run(cmd, **kw):
    p = subprocess.run(cmd, capture_output=True, text=True, **kw)
    return p.returncode, (p.stdout or "") + (p.stderr or "")


# 1 ── build detection ------------------------------------------------------
def read_build_info():
    """Parse .build.info (TSV with a header row) -> (version, interface)."""
    with open(BUILD_INFO, "r", encoding="utf-8", errors="ignore") as f:
        lines = [l.rstrip("\n") for l in f if l.strip()]
    # header names carry their type: "Version!STRING:0|Product!STRING:0|..."
    header = [h.split("!")[0] for h in lines[0].lstrip("|").split("|")]
    for line in lines[1:]:
        cols = line.lstrip("|").split("|")
        row = dict(zip(header, cols))
        ver = row.get("Version") or row.get("Version (Install)") or ""
        m = re.match(r"(\d+)\.(\d+)\.(\d+)", ver)
        if m:
            major, minor, patch = (int(x) for x in m.groups())
            interface = major * 10000 + minor * 100 + patch
            return ver, interface
    raise RuntimeError("no Version column in .build.info")


def update_toc(interface):
    toc = os.path.join(ADDON, "SophieScript2.toc")
    with open(toc, "r", encoding="utf-8") as f:
        text = f.read()
    new, n = re.subn(r"^## Interface:.*$", f"## Interface: {interface}",
                     text, count=1, flags=re.M)
    if n == 0:
        new = f"## Interface: {interface}\n" + text
    if new != text:
        with open(toc, "w", encoding="utf-8", newline="\n") as f:
            f.write(new)
        return True
    return False


# 2 ── syntax checks --------------------------------------------------------
def check_lua():
    files = [os.path.join(ADDON, f) for f in os.listdir(ADDON) if f.endswith(".lua")]
    cmd = [UV, "run", "--with", "lupa", "python", os.path.join(TOOLS, "luacheck.py")] + files
    rc, out = run(cmd)
    for line in out.splitlines():
        log("lua", line.strip())
    if rc != 0 or "err" in out.lower():
        fail("lua", "syntax check failed")
    return rc == 0


def check_channels():
    """The addon's beacon channel list must equal the reader's CHANNELS."""
    cmd = [UV, "run", "--with", "lupa", "python", os.path.join(TOOLS, "channelcheck.py")]
    rc, out = run(cmd)
    for line in out.splitlines():
        log("channels", line.strip())
    if rc != 0:
        fail("channels", "addon/reader beacon channel mismatch")
    return rc == 0


def check_bind():
    """An entry whose spell is on no action bar still gets a key bound
    (SPELL <name> -> a free F-key); see tools/bindtest.py."""
    cmd = [UV, "run", "--with", "lupa", "python", os.path.join(TOOLS, "bindtest.py")]
    rc, out = run(cmd)
    lines = [l for l in out.strip().splitlines() if l.strip()]
    log("bind", lines[-1] if lines else "(no output)")
    if rc != 0:
        fail("bind", "auto-binding test failed: " + " | ".join(lines[:6]))
    return rc == 0


def check_cc():
    """The CC / interrupt condition logic (tools/cctest.py)."""
    cmd = [UV, "run", "--with", "lupa", "python", os.path.join(TOOLS, "cctest.py")]
    rc, out = run(cmd)
    lines = [l for l in out.strip().splitlines() if l.strip()]
    log("cc", lines[-1] if lines else "(no output)")
    if rc != 0:
        fail("cc", "interrupt logic test failed: " + " | ".join(l for l in lines if l.startswith("FAIL"))[:400])
    return rc == 0


def check_aura():
    """The aura-expiry condition (tools/auratest.py)."""
    cmd = [UV, "run", "--with", "lupa", "python", os.path.join(TOOLS, "auratest.py")]
    rc, out = run(cmd)
    lines = [l for l in out.strip().splitlines() if l.strip()]
    log("aura", lines[-1] if lines else "(no output)")
    if rc != 0:
        fail("aura", "aura-expiry test failed: " + " | ".join(l for l in lines if l.startswith("FAIL"))[:400])
    return rc == 0


def check_e():
    """The E button logic (tools/etest.py)."""
    cmd = [UV, "run", "--with", "lupa", "python", os.path.join(TOOLS, "etest.py")]
    rc, out = run(cmd)
    lines = [l for l in out.strip().splitlines() if l.strip()]
    log("e", lines[-1] if lines else "(no output)")
    if rc != 0:
        fail("e", "E button test failed: " + " | ".join(l for l in lines if l.startswith("FAIL"))[:400])
    return rc == 0


def check_cd():
    """The reader's cooldown tracking (tools/cdtest.py)."""
    cmd = [PYTHON, os.path.join(TOOLS, "cdtest.py")]
    rc, out = run(cmd)
    lines = [l for l in out.strip().splitlines() if l.strip()]
    log("cd", lines[-1] if lines else "(no output)")
    if rc != 0:
        fail("cd", "cooldown tracking test failed: " + " | ".join(l for l in lines if l.startswith("FAIL"))[:400])
    return rc == 0


def check_py():
    import py_compile
    ok = True
    for f in ("ss2reader.py", "wowmem.py", "holdkey.py"):
        try:
            py_compile.compile(os.path.join(READER, f), doraise=True)
        except Exception as e:
            ok = False
            fail("py", f"{f}: {e}")
    if ok:
        log("py", "reader compiles")
    return ok


# 3 ── live beacon self-test ------------------------------------------------
def wow_running():
    rc, out = run(["tasklist", "/FI", "IMAGENAME eq Wow.exe", "/FO", "CSV", "/NH"])
    return "wow.exe" in out.lower()


def beacon_selftest():
    sys.path.insert(0, READER)
    import ss2reader as r
    try:
        mem = r.WowMem()
    except Exception as e:
        fail("beacon", f"cannot open Wow.exe: {e}")
        return False
    t = time.time()
    bc = r.Beacons(mem)
    missing = [c for c in r.CHANNELS if c not in bc.addrs]
    vals = bc.read()
    log("beacon", f"{len(bc.addrs)}/{len(r.CHANNELS)} channels in {time.time() - t:.1f}s")
    if missing:
        fail("beacon", f"missing channels: {missing}")
    cal = vals.get("calibrate")
    if cal is None or abs(cal - 777.0) > 0.5:
        fail("beacon", f"calibrate reads {cal}, expected 777")
    else:
        log("beacon", r.describe(vals).replace("\n", "\n         "))
    return not FAILED


# 4 ── deploy ---------------------------------------------------------------
def deploy_local():
    dst = os.path.join(WOW_LOCAL, r"Interface\AddOns\SophieScript2")
    rc, out = run(["robocopy", ADDON, dst, "/MIR", "/NFL", "/NDL", "/NJH", "/NJS"])
    if rc >= 8:
        fail("deploy", f"robocopy local failed rc={rc}: {out.strip()}")
    else:
        log("deploy", f"addon -> {dst} (robocopy rc={rc})")


def deploy_pc():
    if not os.path.isdir(rf"\\{PC_HOST}\C$"):
        log("deploy-pc", f"{PC_HOST} not reachable, skipped")
        return False
    dst = os.path.join(PC_WOW, r"Interface\AddOns\SophieScript2")
    rc, out = run(["robocopy", ADDON, dst, "/MIR", "/NFL", "/NDL", "/NJH", "/NJS"])
    if rc >= 8:
        fail("deploy-pc", f"robocopy failed rc={rc}: {out.strip()}")
        return False
    log("deploy-pc", f"addon -> {dst}")
    if os.path.isdir(rf"\\{PC_HOST}\C$"):
        rc, out = run(["robocopy", READER, PC_READER, "/MIR", "/NFL", "/NDL", "/NJH",
                       "/NJS", "/XD", "__pycache__"])
        log("deploy-pc", f"reader -> {PC_READER} (rc={rc})")
    return True


# 5 ── git ------------------------------------------------------------------
def git(*args):
    rc, out = run(["git", "-C", ROOT] + list(args))
    return rc, out.strip()


def push():
    rc, out = git("status", "--porcelain")
    if not out:
        log("git", "nothing to commit")
    else:
        git("add", "-A")
        rc, out = git("commit", "-m", f"ci: {time.strftime('%Y-%m-%d %H:%M')}")
        log("git", out.splitlines()[0] if out else "committed")
    rc, out = git("push")
    if rc != 0:
        fail("git", out[-400:])
    else:
        log("git", "pushed")


def main():
    args = sys.argv[1:]
    log("ci", f"python {PYTHON}")
    try:
        ver, interface = read_build_info()
    except Exception as e:
        fail("build", str(e))
        ver, interface = None, None
    if interface:
        changed = update_toc(interface)
        log("build", f"WoW {ver} -> Interface {interface} "
                     f"({'toc updated' if changed else 'toc already current'})")
    check_lua()
    check_channels()
    check_bind()
    check_cc()
    check_aura()
    check_e()
    check_cd()
    check_py()
    if wow_running():
        beacon_selftest()
    else:
        log("beacon", "Wow.exe not running, skipped live self-test")
    if "--no-deploy" not in args:
        deploy_local()
    if "--deploy-pc" in args:
        deploy_pc()
    if "--push" in args:
        push()

    if FAILED:
        print("\nCI FAILED:")
        for f in FAILED:
            print("  -", f)
        sys.exit(1)
    print("\nCI OK")


if __name__ == "__main__":
    main()
