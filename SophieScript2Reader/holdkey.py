"""Hold a key for N seconds via SendInput scancodes (test helper).

    python holdkey.py W 2.5
    python holdkey.py D 1.0
"""
import ctypes
import sys
import time

import ss2reader as r

SCAN = {"W": 0x11, "A": 0x1E, "S": 0x1F, "D": 0x20, "SPACE": 0x39,
        "SHIFT": 0x2A, "TAB": 0x0F, "ESC": 0x01}


def main():
    key = sys.argv[1].upper()
    secs = float(sys.argv[2]) if len(sys.argv) > 2 else 1.0
    sc = SCAN[key]
    down = r._key_event(sc)
    up = r._key_event(sc, up=True)
    arr = (r.INPUT * 1)(down)
    r.user32.SendInput(1, ctypes.byref(arr), ctypes.sizeof(r.INPUT))
    time.sleep(secs)
    arr = (r.INPUT * 1)(up)
    r.user32.SendInput(1, ctypes.byref(arr), ctypes.sizeof(r.INPUT))


if __name__ == "__main__":
    main()
