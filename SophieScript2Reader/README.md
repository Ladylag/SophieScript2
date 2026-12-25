# SophieScript2Reader

External rotation reader for the `SophieScript2` addon (path 3: read-only
memory + SendInput; no injection, no hooks, no writes to Wow.exe).

Requires the `SophieScript2` addon installed in `_retail_\Interface\AddOns`
and enabled in game — the addon publishes the secret numbers through its
StatusBar "beacon" (see `../DESIGN.md`).

## Run

```
python ss2reader.py            # run the rotation until Ctrl+C
python ss2reader.py --dry      # print the state and the chosen trigger, send nothing
python ss2reader.py --once     # print one decoded beacon snapshot
python ss2reader.py --time 20  # run for 20 seconds then exit
```

Only Python's standard library is needed (3.10+).

On start it scans Wow.exe once (~20 s) to find the beacon channels and caches
the addresses in `beacon_cache.json` keyed by WoW's pid. Later starts are
instant; the cache is trusted only while the `calibrate` channel reads 777.

## Keys

The reader presses the key the addon binds to each spell (F1..F12 for triggers
1-12, SHIFT-F1..SHIFT-F8 for 13-20) using real scancodes through SendInput,
30-80 ms after deciding, at most once per 0.12 s, and only while Wow.exe is the
foreground window.

## Files

* `ss2reader.py` — beacon reader + rotation engine.
* `wowmem.py` — minimal ReadProcessMemory / region walker.
* `holdkey.py` — test helper: hold a movement key for N seconds.
* `beacon_cache.json` — generated cache of channel addresses (per WoW pid).
