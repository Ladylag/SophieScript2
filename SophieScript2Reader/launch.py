"""Start the SophieScript2 reader, making sure only one copy is running.

Called by "Start SophieScript2.cmd" (and the desktop shortcut).  Any other
reader process (python running ss2reader.py or launch.py) is stopped first,
then the reader runs in this process.  So clicking the shortcut always
restarts it cleanly, and there is never more than one instance.

Extra arguments are passed through to ss2reader.py (e.g. --dry, --no-update).
"""
import os
import runpy
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
READER = os.path.join(HERE, "ss2reader.py")


def kill_other_readers():
    """Stop every other reader process (not this one)."""
    ps = (
        "Get-CimInstance Win32_Process -Filter \"Name like 'python%'\" | "
        "Where-Object { $_.ProcessId -ne " + str(os.getpid()) + " -and $_.CommandLine -and "
        "($_.CommandLine -like '*ss2reader.py*' -or $_.CommandLine -like '*launch.py*') } | "
        "ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue; "
        "$_.ProcessId }"
    )
    try:
        out = subprocess.run(
            ["powershell", "-NoProfile", "-Command", ps],
            capture_output=True, text=True, timeout=20,
        ).stdout.strip()
    except Exception as e:  # no PowerShell? just carry on
        print("launch: could not check for old readers:", e)
        return
    for pid in out.split():
        print("launch: stopped old reader pid", pid)
    if out:
        time.sleep(0.3)  # let the old process release Wow.exe


def main():
    kill_other_readers()
    sys.argv = [READER] + sys.argv[1:]
    runpy.run_path(READER, run_name="__main__")


if __name__ == "__main__":
    main()
