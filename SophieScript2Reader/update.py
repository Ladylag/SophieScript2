"""Self-update from GitHub.

Deployment is "push to GitHub, then the reader pulls": on start (and every
--update-interval seconds while running) this downloads the repo zip and
copies

    SophieScript2/        ->  <WoW>\\_retail_\\Interface\\AddOns\\SophieScript2
    SophieScript2Reader/  ->  this folder (skipping runtime files)

so a `ci.py --push` on VRQUEEN reaches the Gaming PC without SMB, without a
scheduled task and without Melanie.

Environment overrides:
    SS2_WOW   WoW _retail_ folder (default C:\\Program Files (x86)\\World of Warcraft\\_retail_)
    SS2_REPO  GitHub owner/name (default Ladylag/SophieScript2)
    SS2_BRANCH default main
"""
import io
import json
import os
import shutil
import tempfile
import time
import urllib.request
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.environ.get("SS2_REPO", "Ladylag/SophieScript2")
BRANCH = os.environ.get("SS2_BRANCH", "main")
WOW_RETAIL = os.environ.get("SS2_WOW", r"C:\Program Files (x86)\World of Warcraft\_retail_")
SKIP = {"status.json", "status.json.tmp", "reader.log", "beacon_cache.json",
        "__pycache__", "config.json", "updated.txt"}
MARKER = os.path.join(HERE, "updated.txt")


def zip_url():
    return f"https://codeload.github.com/{REPO}/zip/refs/heads/{BRANCH}"


def fetch(timeout=20):
    req = urllib.request.Request(zip_url(), headers={"User-Agent": "SophieScript2Reader"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def _write_if_changed(path, data):
    try:
        with open(path, "rb") as f:
            if f.read() == data:
                return False
    except OSError:
        pass
    tmp = path + ".new"
    with open(tmp, "wb") as f:
        f.write(data)
    os.replace(tmp, path)
    return True


def update(verbose=True, wow_retail=None):
    """Download the latest repo zip and deploy addon + reader.  Returns the
    number of files changed, or -1 when the download failed."""
    wow_retail = wow_retail or WOW_RETAIL
    try:
        blob = fetch()
    except Exception as e:
        if verbose:
            print(f"update: download failed ({e}); using local files")
        return -1
    changed = 0
    addon_dst = os.path.join(wow_retail, "Interface", "AddOns", "SophieScript2")
    os.makedirs(addon_dst, exist_ok=True)
    try:
        zf = zipfile.ZipFile(io.BytesIO(blob))
    except Exception as e:
        if verbose:
            print(f"update: bad zip ({e})")
        return -1
    names = zf.namelist()
    root = names[0].split("/")[0] + "/" if names else ""
    for n in names:
        if n.endswith("/"):
            continue
        rel = n[len(root):]
        parts = rel.split("/")
        if parts[0] == "SophieScript2" and len(parts) == 2:
            changed += _write_if_changed(os.path.join(addon_dst, parts[1]), zf.read(n))
        elif parts[0] == "SophieScript2Reader" and len(parts) == 2 and parts[1] not in SKIP:
            changed += _write_if_changed(os.path.join(HERE, parts[1]), zf.read(n))
    try:
        with open(MARKER, "w") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S"))
    except OSError:
        pass
    if verbose:
        print(f"update: {changed} file(s) changed from {REPO}@{BRANCH}")
    return changed


if __name__ == "__main__":
    print("changed:", update())
