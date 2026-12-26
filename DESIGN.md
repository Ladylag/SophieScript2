# SophieScript2 â€” design

A modern replacement for Sophie's decade-old SophieScript (a WoW addon that
painted a pixel colour which AutoHotkey watched), for retail WoW 12.1.7
(Midnight) where the addon Lua API hands out **secret values** in combat.

## The problem

In 12.0+ `UnitHealth`, `UnitHealthMax`, `UnitPower`, `UnitPowerMax`,
`UnitHealthPercent` return *secret* numbers. Addon Lua cannot compare, add or
otherwise use them (measured in game: `attempt to compare local 'h' (a secret
number value, while execution tainted by ...)`). So the addon cannot decide
"am I below 70% health?" or "do I have enough rage?".

Plain (non-secret) values the addon *can* still use, verified in game with
`issecretvalue`:

| API | plain? |
|---|---|
| `C_Spell.IsSpellUsable`, `C_Spell.IsSpellInRange` | yes |
| `C_SpellBook.IsSpellKnown` | yes |
| `C_UnitAuras.GetPlayerAuraBySpellID` (nil or table) | yes |
| `UnitExists`, `UnitCanAttack`, `UnitIsDead`, `UnitAffectingCombat` | yes |
| `UnitName` | yes |
| `C_NamePlate.GetNamePlates()` | yes (but `np.namePlateUnitToken` is nil in 12.x â€” the token is `np.UnitFrame.unit`) |
| `UnitHealth`, `UnitHealthMax`, `UnitPower`, `UnitPowerMax` | **NO (secret)** |

## The solution: path 3 + a memory beacon

Three paths were considered:

1. **Unlock Lua** (patch the secret-value checks in Wow.exe) â€” touches code
   pages and hooks; exactly what Warden hashes for. Rejected as the default.
2. **Pure AHK / pixel bridge** (what the old addon did) â€” cannot carry the
   secret numbers, so it cannot do HP/rage thresholds. Dropped as the product
   (kept only as a test harness).
3. **External reader** â€” a separate process that only calls
   `ReadProcessMemory` (no injection, no hooks, no writes to Wow.exe) and
   sends keys with `SendInput` (real scancodes, jittered timing, only while
   Wow.exe is the foreground window). **Chosen.**

### The beacon transport

Path 3 needs the secret numbers out of the game. Reading them from WoW's
`CGUnit` structs would mean reverse-engineering offsets that move every patch.
Instead the **addon** hands the numbers over through the UI:

* Each beacon channel is a `StatusBar` frame (`SS2Beacon_<channel>`, 4x4 px,
  alpha 0) whose `max` is a unique **magic float** and whose `value` is set to
  the secret number. `SetValue` accepts a secret number and the C++ widget
  stores `[max][value]` as two adjacent float32s.
* The reader scans Wow.exe memory for the magic float and reads the float
  right after it â€” **the secret value, with no WoW struct offsets at all**.
* float32 spacing at 1.2e8 is 8, so magic values step by 8:
  `MAGIC = 123456000`, channel *i* = `MAGIC + (i-1)*8`.
* All magic values are within 64 ULPs of MAGIC, so the top three bytes of the
  little-endian float are identical, so **one 3-byte search** over readable
  memory finds every channel (cached in `beacon_cache.json` and reused while
  the `calibrate` channel still reads 777). The search runs over ~8 GB of
  readable memory on 8 threads (`locate()` splits the regions evenly across a
  ThreadPoolExecutor; ReadProcessMemory releases the GIL), about 8 s instead of
  ~27 s single-threaded. `locate(near=old_anchor)` first tries a +-64 MB window
  around the previous anchor (~0.15 s) in case a rebuilt set of frames landed
  next to the old ones, and falls back to the full scan when that finds only
  some of the 308 channels (in practice the frames sit in clusters up to 7 GB
  apart, so the full scan is what normally runs).
* Channel 10 (`calibrate`) is the constant 777: an offset self-check. If the
  reader does not see 777 next to its magic it re-scans.

### Channel layout (453 channels, order is shared by `Beacon.lua` and `ss2reader.py`)

| # | channel | meaning |
|---|---|---|
| 1-4 | health, healthMax, power, powerMax | player (secret numbers) |
| 5-6 | targetHealth, targetHealthMax | target |
| 7 | enemyCount | attackable, alive nameplates |
| 8 | inCombat | 1/0 |
| 9 | targetExists | 1/0 |
| 10 | calibrate | 777 |
| 11 | dead | player dead 1/0 |
| 12 | targetIsEnemy | 1/0 |
| 13 | nameplateCount | all nameplates |
| 14 | petCount | attackable nameplates with Slam in range |
| 15 | mask | bitmask of triggers whose plain conditions pass |
| 16-22 | targetAuraCount, targetAura1..6 | aura spell IDs on the target |
| 23-30 | targetName1..8 | target name, 3 UTF-8 bytes per channel (24 bytes) |
| 31-60 | np{i}_health/healthMax/inRange/auraCount/aura1/aura2 | nameplate i = 1..5 |
| 61-100 | np{i}_name1..8 | nameplate i name (3 bytes per channel) |
| 101-105 | np{i}_isEnemy | nameplate i attackable |
| 106-114 | playerAuraCount, playerAura1..8 | aura spell IDs on the player |
| 115 | enabled | 1 = rotation ON, 0 = OFF (the backtick toggle) |
| 116-139 | key1..key24 | numeric key code the reader should press for entry i (0 = none read) |
| 140 | cdNow | GetTime() at the moment the cooldowns were read |
| 141-164 | cdStart1..cdStart24 | C_Spell.GetSpellCooldown / C_Item.GetItemCooldown startTime per entry |
| 165-188 | cdDur1..cdDur24 | ... duration per entry |
| 189-212 | hpBelow1..hpBelow24 | reader-side condition: player hp% < N (0 = none) |
| 213-236 | hpAbove1..hpAbove24 | reader-side condition: player hp% > N (0 = none) |
| 237-260 | rageAtLeast1..rageAtLeast24 | reader-side condition: rage >= N (0 = none) |
| 261-284 | rageBelow1..rageBelow24 | reader-side condition: rage < N (0 = none) |
| 285-308 | spell1..spell24 | spell ID of entry i (0 for items / plain key entries); names the entry in the reader log |

24 entries is the cap: the addon evaluates the plain conditions into a
float32-safe 24-bit `mask` and the reader checks bit i-1, so a rotation can
never be longer than 24. Entries past the end of the active rotation read 0.

The reader finds the magic floats by scanning memory for the 3-byte float32
suffix of the magic value. That suffix is shared by 192 consecutive channels
(0x4ceb7940..0x4ceb79ff) and rolls over for channels 193+, so `ss2reader.py`
builds one suffix per run (`MAGIC_SUFFIXES`) and searches for all of them in
one pass. (Found 2026-12-25: with only the first suffix, channels 193-308 were
never located.) Chunk reads never cross a region end either (reading 8 bytes
past the region failed the whole read and lost every channel in that chunk).

`C_Spell.IsSpellUsable` ignores cooldowns (it stays true while a spell is on
cooldown) and in combat the cooldown numbers are secret, so the addon publishes
startTime/duration raw and the reader skips a trigger while
`cdStart + cdDur - cdNow > 0.2`. Without this the rotation sticks on the
highest-priority spell forever.

`C_Spell.GetSpellCooldown` has two shapes in 12.x. When the spell is on its
own cooldown it reports the real thing (startTime = the cast, duration = 8.1 s
for Shield Slam). While the spell only sits on the global cooldown it reports
the GCD instead: duration 1.35 s, startTime = the most recent cast of anything
(so the startTime keeps moving as the rotation casts), and the same startTime
can show 1.35 first and 8.1 a moment later. The API also returns 0/0 for a
spell that is off cooldown. Taking the raw duration as the cooldown let a GCD
sample replace Shield Slam's 8.1 s cooldown, so remaining fell under 0.2 s
about 1.15 s after the cast and the reader pressed Shield Slam over and over
(84 presses in one 4-minute log window, 14 of them inside a real cooldown).

So the reader keeps `CD_EXPIRY[i] = (startTime, expiry)` through
`track_cooldowns(state)`, called on every beacon read:

* a sample with duration <= `GCD_MAX` (1.6 s) is the GCD: it never shrinks a
  cooldown that is still running (the stored start is kept), and it only
  starts a new expiry when the old one has passed;
* a sample with a longer duration is the spell's own cooldown: the same
  startTime (tolerance 0.05 s) keeps the furthest expiry, a new startTime is a
  new cast and replaces it;
* 0/0 drops the entry only once the stored expiry has passed.

Replaying the old status log through this tracker gives 0 early Shield Slam
presses (was 14). The addon also records `cd.isActive` (a NeverSecret boolean in
12.0.1) in `SS.Beacon.cdActive` so the in-game panel and the editor footer can
label an entry "on cooldown" instead of offering it as the next press.

### Reading the player's real key bindings

The addon does not impose keys: `Bridge.lua` reads what the player actually
presses for each rotation entry (spell, item, macro or plain key) and publishes
a numeric **key code** on channel `key<i>`.

* `Br:FindKey(trig)` looks first at the action bars (and pet/stance bars):
  `Br:ScanActionBars` walks the button frames (`ActionButton1..12`,
  `MultiBar*Button*`, `StanceButton*`, `PetActionButton*`), reads `frame.action`
  (the action slot), and `Br:SlotMatches` compares `GetActionInfo(slot)` with the
  entry: spell ID, item ID (including the `item:ID` string form) or macro name.
  The first matching button whose `GetBindingKey("<BAR>BUTTON<n>")` gives a key
  the reader can press wins (`src = "bar"`).
* Otherwise it falls back to a direct binding of `Br:BindingString(trig)`:
  `SPELL <name>`, `ITEM <name>` or `MACRO <name>` (Key Bindings -> Other).
* If neither exists, `ReadBindings(true)` binds a free key out of combat
  (`SaveBindings(2)`) and marks it `auto`. The pool `Br.AUTO_KEYS` is F5-F12,
  SHIFT-F5..SHIFT-F12, SHIFT-1..9 -- no ALT/CTRL combos (they were awkward in
  game) and **no F1..F4 in any form** (plain or SHIFT-), because global.ahk
  uses F1..F4 to switch computers (`Br.BANNED_KEYS`). An old auto-binding on a
  banned key is removed (`SetBinding(key, nil)`) and the entry takes a fresh
  key; action-bar bindings are the player's own and are left alone. The
  reader's fallback `KEYS` list uses the same order. `Br:FreeKey` only takes a key
  whose `GetBindingAction(k)` is empty and that is not in `Br.RESERVED`
  (movement keys W A S D Q E R F Z X C V, N for talents, M, P, B, T, Y, H, J,
  K, L, O, I, U, G, TAB, SPACE, backtick). Nothing already bound is overwritten.
* A rotation entry can also be a plain **key** entry (e.g. Tab = Acquire
  Target): the key is fixed on the entry instead of being looked up.
* Key code = base * 8 + mods (mods 1 SHIFT, 2 CTRL, 4 ALT). The base table is
  shared: `Br.KeyIds` in Bridge.lua and `KEY_NAMES` / `SCAN` in ss2reader.py
  (digits, `-`, `=`, F1-F12, A-Z, punctuation, SPACE, TAB). A key outside the
  table reads as 0 and the reader falls back to its old F1..F12 list.
* Refreshed on `PLAYER_LOGIN`, `PLAYER_REGEN_ENABLED`, and the events
  `UPDATE_BINDINGS`, `UPDATE_MACROS`, `ACTIONBAR_SLOT_CHANGED` (debounced to
  the next 0.1 s tick, out of combat). `/ss bind` re-reads on demand and
  prints the report; `/ss bindings` prints it without re-reading.

Nameplates are sorted attackable-first, so `np1..npN` are the enemies.

### Division of labour

* **Addon** (`SophieScript2`): holds the rotation data (`Rotation.lua`: named
  rotations, each an ordered list of up to 24 entries of kind spell / item /
  macro / key, every entry carrying an `enabled` flag and a list of conditions).
  It evaluates every *plain* condition (usable / in range / aura / in-combat /
  enemy count) and publishes the results as the `mask` bit (bit i-1 = entry i
  passes), plus all the raw numbers, names, aura IDs, per-entry key code,
  cooldown start/duration, spell ID and the reader-side thresholds.
* **Reader** (`SophieScript2Reader/ss2reader.py`): reads the beacon, applies
  the *secret-number* thresholds the addon cannot (`hpBelow` / `hpAbove` /
  `rageAtLeast` / `rageBelow` published per entry), skips entries still on
  cooldown (`cdStart + cdDur - cdNow > 0.2`), picks the first matching entry in
  priority order, and presses its bound key.

### Conditions

`R.CONDS` in `Rotation.lua` is the catalogue the editor offers:

| kind | evaluated by | fields |
|---|---|---|
| inCombat, outOfCombat, hasTarget, noTarget, targetEnemy, usable, inRange | addon | - |
| auraPlayer / noAuraPlayer / auraTarget / noAuraTarget | addon | spell ID |
| enemiesMin | addon | N (attackable nameplates) |
| castRecently | addon | seconds |
| hpBelow, hpAbove, rageAtLeast, rageBelow | **reader** | N (hp %, rage) |
| auraExpiresSoon | **reader** | spell ID + N seconds (kind `spellnum`) |
| auraMissingParty | addon | spell ID (`Conditions.PartyMissingAura`) |
| castingInterruptible | addon | - (see `Cc.lua`) |

`auraMissingParty` ("Party member missing") is true when any living party or
raid member within 40 yards other than the player lacks the aura -- for Battle
Shout, so it is refreshed when someone in the group is missing it.  It walks
`party1..4` and `raid1..40` (deduplicated), skips the dead, uses
`UnitInRange(unit)` as the 40-yard check (an unreadable check counts as in
range) and `C.AuraOnUnit(unit, spellID)` for the aura.

All conditions on an entry must be true (AND). `R.ReaderParams(entry)` folds the
reader-side conditions into the four beacon channels per entry (strictest
wins), and the addon-side ones are evaluated in `R.EvalEntry`.

`auraExpiresSoon` (label "Aura expires within") is true when the player does
NOT have the aura **or** has N seconds or less left on it, so a buff like
Shield Block is refreshed just before it drops instead of after.  The expiry
time is secret in combat, so it is a reader-side condition: channels
`auraSoon<i>` (N, 0 = none), `auraHas<i>` (1 while the aura is on the player)
and `auraExpire<i>` (the aura's `expirationTime` on the GetTime() clock; 0 for
a permanent aura), appended after `chatActive` for 381 channels in all.
`ss2reader.reader_conditions_ok` compares `auraExpire - cdNow` with `auraSoon`;
a permanent aura (expire 0) fails, an absent aura passes.  Only the first such
condition on an entry is used (one triple of channels per entry), and the
editor shows the row as `[spell][icon][N][s]`.  `tools/auratest.py` covers it
in CI.

### Spell names in the editor (proc auras like "Revenge!")

The condition spell box accepts a spell ID or a name.  `C_Spell.GetSpellInfo(name)`
only resolves castable spells, and `GetSpellInfo` is gone in 12.x, so a proc
aura name such as "Revenge!" (5302) came back "spell not found".
`R.FindSpellID(text)` (Rotation.lua) now tries, in order: a numeric ID,
`C_Spell.GetSpellInfo(name)`, then a lower-cased name index built from
`SS.Spells` + `SS.Buffs` via `C_Spell.GetSpellName(id)`, then the same with
trailing `!`/`?`/`.` stripped.  So "Revenge!" -> 5302 and "Revenge" -> 6572
(the ability) resolve, and the aura condition "You have [Revenge!]" works.
`R.FromCursor` (drag and drop) uses the same helper.  `tools/auratest.py`
checks the lookup.

### Rotation editor

`/ss editor` (or `/ss ui`) opens the Rotation Editor window (`Editor.lua`,
Escape-closable, position saved in `SS.db.editorPos`):

* Left: the entry list. Each row shows a drag handle, an enable checkbox, the
  spell/item icon, the name and a sub-line `[key] source  conditions`; up/down
  buttons move a row; drag a row to reorder it; right-click for
  Copy (with conditions) / Paste below / Duplicate / Delete; drop a spell, item
  or macro from the action bars, spellbook, bags or macro window onto the list
  to add it.
* Right: the selected entry - icon, name, key + source with a "Re-scan keys"
  button, Enabled checkbox, the conditions (numeric or spell edit box, `x` to
  delete), "Add condition..." popup, Copy / Paste below / Delete.
* Toolbar: the Rotation dropdown (list of saved rotations, New rotation...,
  Duplicate current, Rename current..., Delete current) and the "Rotation on"
  checkbox (same as the backtick toggle).
* Footer: what the reader would press next, and a hint line.

Data lives in `SS.db.rotations` (a list of `{name = ..., entries = {...}}`) and
`SS.db.activeRotation`; `R.InitDB()` migrates an old single-rotation save by
seeding "Prot Warrior" from `R.DefaultEntries()`. The default rotation is the
old 20-entry prot list (Shield Block, Ignore Pain, Shield Slam, Thunder Clap,
Revenge, Execute, Slam, Pummel, Thunderous Roar, Ravager, Avatar, Demoralizing
Shout, Shockwave, Storm Bolt, Impending Victory, Charge, Taunt, Battle Shout,
Defensive Stance, Acquire Target).

## Verified end-to-end (VRQUEEN, 2026-12-24)

`Sophietest` (level 2 Human Warrior, Aegwynn) at the tutorial Combat Dummy:

```
player   hp=321/321 (100%) rage=0/100 combat=0 dead=0 calibrate=777.0
target   exists=1 enemy=1 hp=78/78 name='Combat Dummy' auras(0)=[]
plates   total=1 attackable=1 in_melee_range=1
  np1    name='Combat Dummy' enemy=1 hp=78/78 range=1 auras(0)=[]
```

and in combat the reader chose Slam (mask 64 = bit 7), pressed F7 via
SendInput, and rage fell 100 â†’ 80 â†’ 71 â†’ 47 (Slam costs rage) until the dummy
died, then Acquire Target (Tab) re-targeted it.

Second run (same day, after the tutorial kill levelled the character to 3 and
taught Shield Slam): mask 68 (bits 3 and 7) -> the reader pressed F3 (Shield
Slam) until the dummy died, then Tab re-acquired. A backtick OFF made the
reader press nothing while the mask stayed non-zero; a backtick ON resumed.

## In-game controls and UI

* **Backtick (`)** toggles the rotation on/off. Implemented as a WoW key
  binding: `Bindings.xml` declares `SS2_TOGGLE` (defaultKey `` ` ``) and
  `SS2_PANEL`; `Core.lua` defines `BINDING_HEADER_SS2`,
  `BINDING_NAME_SS2_TOGGLE`, `BINDING_NAME_SS2_PANEL` and the globals
  `SophieScript2_Toggle()` / `SophieScript2_TogglePanel()`, and at login binds
  `` ` `` if it is unbound. The state lives in `SS.enabled` (persisted in
  `SS.db.enabled`) and is published on beacon channel 115, so the reader stops
  pressing keys within one poll (~0.25 s) of the toggle.
* **Status panel** (`Panel.lua`): always-on, draggable frame
  `SophieScript2Panel` (saved position `SS.db.panelPos`), refreshed 10x/s from
  the same data the beacon publishes: ON/OFF, in combat, target name, enemy
  count, in melee, "next press: <key>", and the READY trigger rows with their
  keys. When off it reads "reader idle (rotation off)". Hidden/shown with
  `/ss panel`, the `SS2_PANEL` binding, or `/ss toggle` / `/ss on` / `/ss off`.
* Slash commands: `/ss` (help), `/ss on`, `/ss off`, `/ss toggle`, `/ss panel`,
  `/ss check` (binding report), `/ss keys` (re-bind), `/ss editor` (rotation
  editor), `/ss rotations` (list saved rotations), `/ss rotation <name|index>`
  (switch the active rotation).

## Streamer window (`Streamer.lua`) and `/ss why`

**Streamer** (the old Details! Streamer plugin's job), frame
`SophieScript2Streamer`, loaded from `Streamer.lua` (added to the .toc after
`Panel.lua`):

* Top row: the current GCD -- icon and name of the ability that *started* it,
  a bar that drains over the GCD and the seconds left.  The GCD length is
  computed addon-side as `1.5 / (1 + GetHaste()/100)` (clamped 0.75..1.5;
  `GetHaste()` is a plain number), because `C_Spell.GetSpellCooldown` only
  reports the GCD as a moving startTime with a secret start in combat.  A
  cast starts a new GCD only when the previous one has ended (`now >=
  gcdEnd`), so off-GCD abilities (Avatar, Demoralizing Shout) show in the
  history without restarting the bar.  When the GCD ends the row dims to
  "ready" but keeps the ability that started it.
* Below: 5 history rows, newest on top, one row per **confirmed** action.
  A row is only added on `UNIT_SPELLCAST_SUCCEEDED` with `unit == "player"`
  -- the game's own report that a cast went through.  Key presses that were
  swallowed (cooldown, range, no target) never appear.  Duplicate reports of
  the same spell inside 0.05 s are ignored.  Each row: icon, name, time since
  the cast, older rows dimmed; the newest row is highlighted.
* **Secret spellID**: the wiki marks the event's spellID
  `SecretWhenUnitSpellCastRestricted`.  When `issecretvalue(spellID)` is true
  the streamer first tries to match the secret against the rotation's spell
  IDs inside `pcall` (`spellID == sid` yields a secret boolean, only usable
  in a branch if allowed -- an error just means no match), and failing that
  falls back to the addon's own guess: the first entry in the beacon mask
  that is not on cooldown (`guessSpellID`).  Names/icons come from a cache
  warmed at login (`warmCache`, `R.SpellInfo` is plain-guarded), so a cast in
  combat never needs a spell-name lookup.
* Movable: left-drag the title bar; position saved in `SS.db.streamer.pos`.
  Lock/unlock: right-click anywhere on the frame, click the "unlock/locked"
  label in the title bar, or `/ss streamer lock`; state in
  `SS.db.streamer.locked` (locked = drag disabled, still mouse-enabled for
  the right-click).  `/ss streamer` shows/hides it (`SS.db.streamer.show`),
  `/ss streamer reset` recentres it.

**Streamer changes (2026-12-25, after feedback):** ~25% smaller layout
(192 px wide, 18 px rows, 9 px fonts); no "time since cast" column (icon +
name only); off-GCD abilities do not show a 1.5 s GCD -- they fill the bar
instantly.  Off-GCD spells are seeded (`OFF_GCD_SEED`: Shield Block, Ignore
Pain, Avatar, Demoralizing Shout, Shield Wall, Last Stand, Rallying Cry,
Challenging Shout, Spell Reflection) and otherwise learned: a cast landing
more than 0.2 s before the GCD ends proves the cast that started that GCD was
off-GCD, so it is added to `SS.db.streamer.offGcd` and the GCD restarts on
the new cast.

**`/ss why`** (`SS.WhyReport` in `Core.lua`) exists because the mask can only
say *that* an entry failed, not which condition.  For every entry it prints
each condition's result (`type=Y/n/ERR`) and, for spells, the raw answers
with secrets called out: `C_SpellBook.IsSpellKnown`, `IsPlayerSpell`,
`C_Spell.IsSpellUsable` usable + insufficient, `C_Spell.IsSpellInRange`,
`C_Spell.GetSpellCooldown` (startTime/duration/isActive).  If an entry fails
and the spellbook holds a spell with the same *name* but a different ID it
says so ("spellbook ID for this name: ...") -- that is how a wrong spell ID
in a rotation shows up.  The report is also stored in `SS.db.whyReport` so it
survives a `/reload` and can be read out of the SavedVariables file on the
Gaming PC.  A quiet capture runs automatically 1.5 s after
`PLAYER_REGEN_DISABLED` (at most once per 20 s), so just fighting once records
the in-combat answer with no command needed.

**Answered 2026-12-25 (why report from the Gaming PC, level 70 Prot, combat):**
`C_Spell.IsSpellInRange` returns **nil** for self-centred / cone abilities --
Thunder Clap 6343, Revenge 6572, Shockwave 46968 -- and also for Slam 1464,
while Shield Slam 23922, Pummel 6552, Taunt 355 and Impending Victory 202168
return plain true/false.  `C.SpellInRange` maps nil to nil and `R.InRange`
treated nil as out of range, so those entries could never pass `inRange`
(the mask showed them failing even with full rage and 5 enemies).  Fix:
`C.MeleeRange(unit)` (`Conditions.lua`) probes "Attack" (6603) and falls back
to Shield Slam (23922); `R.InRange` uses it whenever the spell's own range
is nil.  Thunderous Roar 384318, Ravager 228920, Avatar 107574 and Storm
Bolt 107570 are simply not learned on that character (`known=false`,
`IsPlayerSpell=false`) -- correct behaviour, not a bug.  Execute 163201 was
`usable=false` at the time because the target was above execute range.

### CC / interrupt intelligence (`Cc.lua`)

The condition **"casting interruptible spell"** (`castingInterruptible` in
`Rotation.CONDS`, evaluated by `Cc.InterruptOK(e)`) answers: should this
entry's interrupt or stun go on the target right now?

* target is casting or channelling (`UnitCastingInfo` / `UnitChannelInfo`;
  only `name` is truth-tested, because a secret non-boolean may be tested in
  12.x while a secret boolean may not -- so `notInterruptible` and
  `castingSpellID` are read only when `not issecretvalue`);
* the cast is interruptible: `notInterruptible` from the API when it is
  plain, else the remembered per-spell flag (`cc.notInterruptible`), else
  assumed interruptible;
* an interrupt entry (Pummel 6552) passes when the cast is interruptible;
* a stun entry (Shockwave 46968, Storm Bolt 107570) passes only when the mob
  is **not** CC-immune, and either Pummel is on cooldown
  (`C_Spell.GetSpellCooldown(6552).isActive`, a plain boolean) or the cast is
  not interruptible by Pummel at all;
* **hold for a bad spell**: if the current cast is in `cc.bad`, use it;
  otherwise, if any nearby living attackable enemy (target or nameplate) has
  a bad spell in its learned repertoire (`Cc.BadCasterNearby`), hold.

The mob database is organic, in `SS.db.cc`:

```
cc.mobs[name] = { npc = id, immune = true/false, spells = { [spellID] = n }, last = t }
cc.bad[spellID] = true               -- /ss bad  (marks the target's current cast)
cc.badNames[spellID] = "Name"
cc.notInterruptible[spellID] = true
```

* `UNIT_SPELLCAST_START` / `UNIT_SPELLCAST_CHANNEL_START` record which spells
  each mob casts (target and nameplate units).
* `COMBAT_LOG_EVENT_UNFILTERED` is a **protected event**: registering it
  while the UI is locked (a `/reload` in combat) is blocked by the game and
  pops "SophieScript2 has been blocked from an action only available to the
  Blizzard UI" (`ADDON_ACTION_FORBIDDEN`, `Frame:RegisterEvent`), aborting the
  rest of Cc.lua's load.  Cc.lua therefore registers it out of combat only
  (`InCombatLockdown` check) and retries on `PLAYER_REGEN_ENABLED`.
* `COMBAT_LOG_EVENT_UNFILTERED`: our Shockwave / Storm Bolt landing as
  `SPELL_AURA_APPLIED` -> mob not CC-immune; `SPELL_MISSED` with missType
  `IMMUNE` -> mob is CC-immune.
* A shipped seed table `SS.CcData = { mobs = { [name] = { immune = , bad = } } }`
  is merged if present (wago.tools has no client-side CreatureTemplate in
  12.x, so the seed is optional).
* `/ss cc` prints what the condition sees now (cast state, secret flags, mob
  record, interruptible / pummel-ready / bad-caster-nearby); `/ss cc list`
  lists learned mobs and bad spells; `/ss bad` marks the target's current
  cast as a must-interrupt spell, `/ss bad <spellID>`, `/ss bad list`,
  `/ss bad clear`.

### The E button (intervene / shield charge / charge)

Key **E** runs one macro, `SS2_E`, created and bound by
`Bridge:SetupEMacro()` (out of combat only -- `CreateMacro` / `EditMacro` are
restricted; called on login, on `PLAYER_REGEN_ENABLED` and when bindings
change):

```
#showtooltip Intervene
/cast [@mouseover,help,nodead][@target,help,nodead] Intervene
/cast [@mouseover,harm,nodead][@target,harm,nodead] Shield Charge
/cast [@mouseover,harm,nodead][@target,harm,nodead] Charge
```

So E itself always does: mouseover if there is one, else the target; friendly
-> Intervene; enemy -> Shield Charge while off cooldown, else Charge.  E is
taken over once (`SS.db.eBound`); after that a manual rebind is respected and
the binding is only repaired when E is free.  Intervene = 3411, Shield Charge
= 385952, Charge = 100.

**E is manual** (Sophie, 2026-12-26: the rotation was charging on its own):
the reader does not press E, so E only does something when the player presses
it and the macro runs.  The "E: Intervene / Charge" rotation entry (kind
`key`, key `E`, conditions `inCombat` + `eTarget`) that an earlier build added
is switched off once by `Rotation.MigrateEEntry()` (`SS.db.eEntryOff`); it can
be deleted in `/ss edit`, or re-enabled there to have the rotation press E
automatically again.  The `eTarget` condition (`Conditions.ELogic`) is true
only when the cast E would make can actually land: mouseover if living else
target; friendly -> Intervene off cooldown and in range; enemy -> Shield
Charge if off cooldown and in range, else Charge.  Cooldown is
`C_Spell.GetSpellCooldown(...).isActive` (plain in combat), because
`IsSpellUsable` ignores cooldowns in 12.x.  `tools/etest.py` covers the logic,
the condition, the migration and the macro setup in CI.

### Pummel timing and Spell Reflect (Cc.lua)

Pummel (6552) is only pressed in the right part of the cast
(`Cc.PummelTimingOK`, applied in `Cc.InterruptOK` only when the entry's spell
is Pummel, so Shockwave / Storm Bolt are unaffected):

* **cast** (`UnitCastingInfo`): only in the last **1.25 s** --
  `endsAt - now <= 1.25`;
* **channel** (`UnitChannelInfo`): only from **0.25 s** after it starts --
  `now - startedAt >= 0.25`, with no upper limit.

`startedAt` / `endsAt` come from `startTimeMs` / `endTimeMs` on the GetTime()
clock.  If the game hands them over secret in combat (`nil`), the timing check
passes (Pummel fires as before) and `/ss cc` says `cast times SECRET/unknown`.

The **`spellReflect`** condition ("Incoming spell 0.5s", put it on Spell
Reflect) is `Cc.SpellReflectOK()`: true when an attackable living enemy around
the player (target or nameplate) is casting/channelling a spell **aimed at the
player** whose cast ends within **0.5 s** (`Cc.REFLECT_WINDOW`).  The target of
a cast is not in `UnitCastingInfo`, so it comes from two places: the combat
log's `SPELL_CAST_START` destination GUID (recorded per caster GUID in
`Cc.castDest`, 15 s window) and, as a fallback, the caster's own target
(`UnitIsUnit(unit .. "target", "player")`).  An AoE cast has no destination
GUID, so it does not trigger the condition.  `/ss cc` prints both the Pummel
timing and the reflect state.  `tools/cctest.py` covers all of it.

### Duplicate entries and the ability pool

* A spell can appear on the list more than once with different conditions:
  right-click a row -> **Duplicate** (or Copy / Paste below).
* **Add ability** in the editor toolbar opens the pool: every spell in
  `SS.Spells` (Prot Warrior abilities), sorted by name, marked "(in rotation)"
  when already used.  Picking one appends a new entry with the default
  conditions (in combat, usable, in range).  Deleting an entry is permanent
  (rotations are SavedVariables; `InitDB` only creates defaults when no
  rotation exists) -- the pool is how a deleted ability (e.g. Slam) comes
  back.

### Reset cooldowns (Shield Slam) and the cdActive channels

Shield Slam's cooldown can be reset by the game.  When it is, `GetSpellCooldown`
reports **no cooldown at all** (startTime 0, duration 0, isActive false) --
and while the GCD is running it reports the GCD instead.  `track_cooldowns`
used to keep the remembered expiry whenever the reported numbers were empty
and the old expiry was still in the future, so after a reset the reader
skipped Shield Slam for the rest of the old cooldown and pressed the next
entry (Thunder Clap).

Now the beacon also carries **`cdActive<i>`** (1 while
`C_Spell.GetSpellCooldown(...).isActive` is true, a plain boolean in combat;
24 channels appended after `auraHas<i>`; with the `auraId<i>` / `hasAura<i>` diagnostics below the beacon is **453 channels** in all), and
`track_cooldowns` clears the remembered cooldown when the game reports 0/0 and
either `cdActive` is 0 (ready) or 0/0 has held for `ZERO_RESET_SECS` (0.12 s) --
a single odd sample is ignored.  During a GCD-length sample the real cooldown
is still kept (the GCD never shrinks a running cooldown), so a reset that
happens under a GCD is picked up as soon as the GCD ends.  `tools/cdtest.py`
covers a plain reset, a reset under a GCD, the odd-sample guard, normal expiry
and the GCD/no-shrink rules in CI; the status JSON now lists `cdActive`.

### Aura diagnostics: auraId<i>, hasAura<i>, /ss aura

To see what an aura condition actually checks (the "Revenge!" proc entry), the
beacon appends 24 `auraId<i>` channels (the spell ID of entry i's first aura
condition: auraPlayer / noAuraPlayer / auraTarget / noAuraTarget /
auraMissingParty / auraExpiresSoon; 0 = none) and 24 `hasAura<i>` channels (1
while `C_UnitAuras.GetPlayerAuraBySpellID(auraId)` finds that aura on the
player -- the same call the conditions use).  48 more channels, **453** in all;
`channelcheck` and the reader's `CHANNELS` must change with them.  The status
JSON lists them as `auraIds` and `hasAuras`, along with `spells` (each entry's
spell ID), `playerAuraCount` and `targetAuraCount`.  In game, `/ss aura [id]`
dumps the player's auras and what `GetPlayerAuraBySpellID(id)` returns.

### Aura expiry channel count

Appending `auraSoon<i>`, `auraExpire<i>`, `auraHas<i>` (24 each) after
`chatActive` brings the beacon to **381 channels**; `channelcheck` and the
reader's `CHANNELS` must be updated in the same commit.

### Holding keys while typing in chat

The reader presses with SendInput, so a press while the chat edit box is
open lands in the text being typed.  Channel **309 `chatActive`** (appended
after `spell24`, 1 while typing) is set in `Beacon.lua` from
`ChatEdit_GetActiveWindow()` (falling back to `ChatFrameNEditBox:IsShown()` /
`HasFocus()`, plus `ChatFrameEditBox`).  `ss2reader.py` has `chat_active(state)`
and gates the press on `wow_foreground() and not chat_active(state)`; the
status JSON carries `"chat": 0|1` and the status panel shows
"typing (reader holds keys)".  Adding a channel changes the count to 309 --
both sides must be updated together (`channelcheck` enforces it).

## Deployment without Melanie (GitHub self-update)

The Gaming PC is not reachable from VRQUEEN (no ping, SMB/RDP/WinRM closed),
so GitHub is the transport instead of a push:

1. `ci/ci.py --push` on VRQUEEN commits and pushes to `Ladylag/SophieScript2`.
   The repo is **public** so `codeload.github.com/.../zip/refs/heads/main`
   needs no credentials.
2. On the Gaming PC, `SophieScript2Reader/update.py` runs at reader start
   (skipped with `--no-update`): it downloads that zip, and copies
   `SophieScript2/*` into `_retail_\Interface\AddOns\SophieScript2` and
   `SophieScript2Reader/*` into the reader folder, writing only files that
   changed (tmp + `os.replace`). It skips runtime files (`status.json`,
   `reader.log`, `beacon_cache.json`, `config.json`, `updated.txt`,
   `__pycache__`) and records the count in `updated.txt`. Env overrides:
   `SS2_WOW`, `SS2_REPO`, `SS2_BRANCH`.
3. So "deploying" is just: push from VRQUEEN, then start (or restart) the
   reader on the Gaming PC. An addon-only change also needs `/reload` in game.

Easy start on the Gaming PC:

* `C:\WoWScript\SophieScript2Reader\Start SophieScript2.cmd` -- cd to its
  folder, sets UTF-8 env, uses `python` (pyenv shim) or falls back to
  `C:\Users\ladyl\.pyenv\pyenv-win\versions\3.13.2\python.exe`, runs
  `launch.py %*` and pauses at the end.
* `launch.py` is the single-instance launcher: it finds any other running
  `ss2reader.py` / `launch.py` python process (via
  `Get-CimInstance Win32_Process`) and kills it, then runs the reader
  in-process. So clicking the desktop shortcut always means "restart with
  the latest code", and there is never more than one reader.
* Live self-update: at start, and again every 60 s (`UPDATE_CHECK_SECS`),
  the reader downloads the GitHub zip (`update.py`) and copies any changed
  file into place. If anything changed it re-execs itself (`os.execv`) so
  new reader code applies immediately; addon changes still need `/reload`.
  **Push before running the reader locally on VRQUEEN** -- otherwise the
  update overwrites uncommitted local edits.
* `install.cmd` (run once) creates `SophieScript2.lnk` on the Desktop and in
  the Startup folder pointing at that .cmd, so the reader can start at login.

## Remote live monitoring

The reader can be watched from VRQUEEN while Sophie plays:

* `monitor.py` (`Monitor` class) writes `status.json` atomically every 0.25 s
  and appends to `reader.log` (deduped, rotated at 2 MB), and POSTs the same
  JSON to a push URL (default `http://192.168.50.175:8765/status`; override
  with `--push URL` or env `SS2_PUSH`; `--push none` disables). Push failures
  are swallowed and retried next tick.
* `tools/status_server.py` on VRQUEEN (stdlib `ThreadingHTTPServer`, port
  8765) keeps the latest state and appends every push to
  `tools/reader_status_log.jsonl`. `GET /` is an auto-refreshing HTML page,
  `/latest` and `/status` are plain text, `/json` is raw.
* Windows firewall inbound rule `SophieScript2 status` TCP 8765 from
  `192.168.50.0/24` allows the Gaming PC through.
* Fallbacks when the LAN push cannot be reached: the reader's console window,
  `status.json` and `reader.log` in the reader folder on the Gaming PC.
* The status payload contains the decoded state (hp/rage, target, enemies,
  mask, chosen trigger, press count, last press, time) so a problem can be
  diagnosed from VRQUEEN without touching the Gaming PC.

## Warden / anti-cheat notes

* Warden is a server-pushed module inside Wow.exe; it can change weekly. It
  does memory signature scans, code-page hashing, MPQ hashing, module/driver
  name lookups and API-hook detection.
* A 2021 banwave hit controller-mapping tools for "input not from keyboard or
  mouse" â€” so input shape matters: real scancodes, human-like jitter, only
  while the game is focused.
* Path 3 does none of the things Warden looks for structurally: no code
  patching, no hooks, no injected DLL, no writes to the process. It only
  reads memory and sends keyboard input. Nothing is guaranteed, but this is
  the least-detectable of the three paths.
* The beacon depends only on the StatusBar widget's `[max][value]` float pair
  â€” a layout that has been stable for a decade â€” and self-checks it every run
  via the calibrate channel, so a patch that changes it is detected, not
  silently wrong.

## CI and deployment

`ci/ci.py` on VRQUEEN (the dev box):

1. Reads `.build.info` â†’ `Version` (currently `12.1.7.71586`) â†’ interface
   number `120107`, rewrites `## Interface:` in `SophieScript2.toc`.
2. Lua syntax check of every addon file (lupa), Python syntax check.
3. Live self-test when Wow.exe is running: locate all 308 beacon channels,
   require `calibrate == 777`. `tools/channelcheck.py` (lupa) also compares
   the addon's `Beacon.Channels` with the reader's `CHANNELS` name by name.
4. Deploys the addon to the local `_retail_\Interface\AddOns` (robocopy).
5. `--deploy-pc` copies the addon + reader to the Gaming PC (192.168.50.89,
   Sophie's play machine) when it is reachable. SMB is closed on that PC, so
   the admin-share path usually fails; deployment there is done by Melanie
   (her node has exec on the Gaming PC): both folders were copied on
   2026-12-24 to `_retail_\Interface\AddOns\SophieScript2` and
   `C:\WoWScript\SophieScript2Reader`.
6. `--push` commits and pushes to GitHub `Ladylag/SophieScript2` (created
   2026-12-24, made public the same day for the self-update above).

Gaming PC Python: 3.13.2 via pyenv-win at
`C:\Users\ladyl\.pyenv\pyenv-win\versions\3.13.2\python.exe` (`python` on
PATH runs the pyenv shim). The reader needs only the standard library.

## Assumptions / defaults ledger

* Development box is VRQUEEN (192.168.50.175); deploy target is the Gaming PC
  (192.168.50.89), AddOns at `C:\Program Files (x86)\World of Warcraft\_retail_\Interface\AddOns`.
* Fresh Battle.net account (Starter Edition) in Bitwarden as
  `battle.net (SophieScript dev)`, username `ladylowlatency+wow@gmail.com`,
  BattleTag `SophieScript#1956`, DOB 1987-10-16. Never Sophie's real account.
* Test character: `Sophietest`, Human Warrior, realm Aegwynn.
* Addon name `SophieScript2`; global table `SophieScript2`; `/ss` commands.
* Keybinds F5..F12 / SHIFT-F5..SHIFT-F12 / SHIFT-1..9 (F1..F4 banned: global.ahk).
* AutoHotkey dropped as a product (kept only as an old test harness).
* Beacon: `MAGIC = 123456000`, `STEP = 8`, 308 channels (see the layout table),
  calibrate = 777.
* Toggle key: backtick. Sent to WoW as VK_OEM_3 works; a SendInput scancode
  0x29 alone did not trigger the binding in testing (the reader's F-key
  scancodes do work).
* Status push target: `http://192.168.50.175:8765/status` (VRQUEEN status
  server; starts at login from the Startup script tools/ss2-status-server.vbs, or manually with Start-Process python tools/status_server.py
  8765`); reachability from the Gaming PC across the LAN is still untested.
* Repo `Ladylag/SophieScript2` is public so the Gaming PC can self-update.
* Reader scans one pass with the 3-byte float suffix; caches addresses in
  `SophieScript2Reader/beacon_cache.json` keyed by WoW pid.
* Thresholds applied reader-side come from the entry's conditions (hpBelow /
  hpAbove / rageAtLeast / rageBelow); the default rotation sets Impending
  Victory hp < 70%. Acquire Target (key entry, Tab) is pressed only when
  targetExists == 0 and at most every 1.5 s.
* Reader reattach: when calibrate stops reading 777 the loop compares
  `find_pid()` with the attached Wow.exe pid; if the game restarted it opens a
  fresh `WowMem(newpid)` and rescans (found 2026-12-25: the reader stayed on a
  dead pid after a game restart and pressed nothing).
* Press lockout: after pressing an entry the reader ignores that spell (keyed by
  spell ID, or by entry index for key entries) for `PRESS_LOCKOUT` = 0.4 s, so
  it does not press again before the addon's 0.1 s beacon tick has published
  the new cooldown / GCD (found 2026-12-25: a second press 0.12 s later made
  the game say "not ready yet").
* Cooldown duration flip: `C_Spell.GetSpellCooldown` reports the GCD (1.35 s,
  startTime = the latest cast of anything) while a spell is only on the GCD and
  the spell's own cooldown (8.1 s for Shield Slam) when it has one, and it can
  flip between the two; it returns 0/0 for a spell that is off cooldown. The
  reader's `CD_EXPIRY` / `track_cooldowns` treats durations <= 1.6 s as the GCD
  (never shrinking a running cooldown) and longer ones as the real cooldown, so
  Shield Slam is no longer pressed while it has seconds left (found 2026-12-25:
  the old reader pressed it 84 times in 4 minutes, 14 inside a real cooldown).
  The panel and editor footer read `SS.Beacon.cdActive[i]` (`cd.isActive`) and
  tag on-cooldown entries instead of naming them as the next press.
* Press rate: at most one key per 0.12 s, 30-80 ms random delay before
  SendInput, only while Wow.exe is the foreground window. The press bookkeeping
  (`last_press_at` lockout, `last_by_name`, `last`, and so the `chosen` in the
  status) is only updated when a key is really sent: with WoW in the
  background the old code reset the lockout every tick and the status showed
  the entry alternating between "Shield Block" and "-" (found 2026-12-25).
* A `/reload` rebuilds the beacon frames, so `calibrate` stops reading 777 and
  the reader rescans: it presses nothing while that runs. It was 80 s
  single-threaded on the Gaming PC, which looked like "stopped pressing"
  (found 2026-12-25); it is now ~8 s on VRQUEEN with the threaded scan and the
  log line reports the duration ("rescan: 308/308 channels in 8.2s").
* `WowMem.regions_list()` caches the memory map, so `Beacons.locate()` now
  calls `regions_list(refresh=True)` every time. When WoW restarts while the
  reader is running, the reattach happens seconds after the new process starts,
  when its map is only the first few MB; every rescan after that walked the
  stale little list, took 0.4 s and found 2-3 of 308 channels (found
  2026-12-25 22:06: WoW restarted at 22:06:39, the reader reattached at
  22:06:41 and was blind until it was restarted).
* Scan state for the remote panel: `SCAN_INFO` (state starting / ok / scanning
  / stale / lost, channels found, anchor_ok, hits, last_secs, rescans, clock)
  is published in every status as `scan`, shown as a coloured banner at the top
  of the status page (`tools/status_server.py`) and as the first line of
  `/latest`. The in-game panel cannot see the reader (the reader never writes
  to Wow.exe), so it shows the reader's liveness from the addon's own
  UNIT_SPELLCAST_SUCCEEDED events instead ("reader: pressing (last cast 0.4s
  ago)" / "no cast for 12s"), using `SS.LastCast` set in Core.lua.
* `scriptErrors` is on in the test client; the tutorial quest "Warming Up" is
  ready for turn-in and the tutorial step is "Open your Spellbook and find
  Charge".
