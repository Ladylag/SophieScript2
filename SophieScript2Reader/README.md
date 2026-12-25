# SophieScript2Reader

External rotation reader for the `SophieScript2` addon (path 3: read-only
memory + SendInput; no injection, no hooks, no writes to Wow.exe).

Requires the `SophieScript2` addon installed in `_retail_\Interface\AddOns`
and enabled in game — the addon publishes the secret numbers through its
StatusBar "beacon" (see `../DESIGN.md`).

## Run

On the Gaming PC, double-click `Start SophieScript2.cmd` (or the Desktop /
Startup shortcut made by `install.cmd`). Clicking it **restarts** the reader:
`launch.py` stops any other reader process first, so there is only ever one
instance. From a terminal:

```
python ss2reader.py            # run the rotation until Ctrl+C
python ss2reader.py --dry      # print the state and the chosen trigger, send nothing
python ss2reader.py --once     # print one decoded beacon snapshot
python ss2reader.py --time 20  # run for 20 seconds then exit
python ss2reader.py --no-update  # skip the GitHub self-update at start
python ss2reader.py --push none  # do not POST status anywhere
python ss2reader.py --push http://192.168.50.175:8765/status
```

Only Python's standard library is needed (3.10+).

On start it scans Wow.exe once (~20 s) to find the beacon channels and caches
the addresses in `beacon_cache.json` keyed by WoW's pid. Later starts are
instant; the cache is trusted only while the `calibrate` channel reads 777.

## In game

* Backtick (`` ` ``) toggles the rotation on/off (addon binding `SS2_TOGGLE`).
  The reader sees the new state on beacon channel 115 and stops pressing keys.
* The addon's status panel (top-left) shows ON/OFF, combat, target, enemies,
  in melee, the next key it expects and which triggers are READY.

## Self-update

Unless `--no-update` is given, the reader downloads
`https://codeload.github.com/Ladylag/SophieScript2/zip/refs/heads/main` and
copies changed files: `SophieScript2/*` into the WoW AddOns folder and
`SophieScript2Reader/*` next to itself. An addon change also needs `/reload`
in game. Env overrides: `SS2_WOW` (the `_retail_` folder), `SS2_REPO`,
`SS2_BRANCH`.

**Live update:** if the update changed anything, the reader restarts itself
(`os.execv`) so the new code runs immediately, and while running it checks for
new code every 60 s and restarts into it the same way. Nothing to do on the
PC after a `ci.py --push` on VRQUEEN — only the addon half still needs
`/reload` in game.

## Status / live monitoring

`monitor.py` writes `status.json` and `reader.log` in this folder every
~0.25 s and POSTs the same JSON to `http://192.168.50.175:8765/status`
(VRQUEEN's `tools/status_server.py`). Failures are ignored and retried.
Disable with `--push none` or env `SS2_PUSH=none`.

## Keys

The reader presses whatever key the addon read from the player's real key
bindings (beacon channels `key1..key20`, a numeric key code; see
`Br.KeyIds` in the addon's Bridge.lua and `KEY_NAMES`/`SCAN` here). If a code
is 0 the reader falls back to F1..F12 / SHIFT-F1..SHIFT-F8. Keys are sent as
real scancodes through SendInput (modifiers SHIFT/CTRL/ALT supported),
30-80 ms after deciding, at most once per 0.12 s, and only while Wow.exe is the
foreground window.

The addon re-reads the bindings at login, after every fight and on
`UPDATE_BINDINGS` / `UPDATE_MACROS` / `ACTIONBAR_SLOT_CHANGED`; `/ss bind`
forces a re-read and prints the report, `/ss bindings` just prints it.

## Files

* `ss2reader.py` — beacon reader + rotation engine.
* `wowmem.py` — minimal ReadProcessMemory / region walker.
* `monitor.py` — status.json / reader.log / HTTP push.
* `update.py` — GitHub self-update.
* `launch.py` — single-instance launcher: stops any other reader, runs ss2reader.
* `Start SophieScript2.cmd` — launcher (finds Python, runs launch.py, pauses).
* `install.cmd` — one-time Desktop + Startup shortcut.
* `holdkey.py` — test helper: hold a movement key for N seconds.
* `beacon_cache.json` — generated cache of channel addresses (per WoW pid).
* `status.json`, `reader.log`, `updated.txt` — runtime files (not synced).
