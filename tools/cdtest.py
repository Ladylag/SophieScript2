"""Offline test of the reader's cooldown tracking (ss2reader.track_cooldowns /
choose), especially a cooldown that the game RESETS (Shield Slam's proc).

    python tools/cdtest.py
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "SophieScript2Reader"))

import ss2reader as r  # noqa: E402

FAILS = []
COUNT = [0]


def check(name, got, want):
    COUNT[0] += 1
    if got != want:
        FAILS.append("%s: got %r, want %r" % (name, got, want))


def state(now, ss=None, tc=None, ss_act=None, tc_act=None):
    """Beacon snapshot: entry 1 Shield Slam, entry 2 Thunder Clap."""
    st = {"enabled": 1, "mask": (1 << 0) | (1 << 1), "cdNow": now,
          "health": 100, "healthMax": 100, "power": 50, "powerMax": 130,
          "key1": 232, "key2": 232,
          "spell1": 23922, "spell2": 6343}
    for i, (v, act) in enumerate(((ss, ss_act), (tc, tc_act)), start=1):
        if v is None:
            st[f"cdStart{i}"] = 0
            st[f"cdDur{i}"] = 0
        else:
            st[f"cdStart{i}"], st[f"cdDur{i}"] = v
        if act is not None:
            st[f"cdActive{i}"] = act
    return st


def feed(st):
    r.track_cooldowns(st)
    return st


def chosen(st):
    return r.choose(st)[0]


def main():
    r.CD_EXPIRY.clear()
    r.ZERO_SINCE.clear()

    # Shield Slam cast at t=1000: 8 s cooldown, GCD 1.35 s
    feed(state(1000.0, ss=(1000.0, 1.35), tc=None, ss_act=1))
    feed(state(1000.1, ss=(1000.0, 8.0), tc=None, ss_act=1))
    check("on cooldown: remaining ~7.9", round(r.cooldown_remaining(state(1000.1), 1), 1), 7.9)
    check("on cooldown: Thunder Clap is chosen", chosen(feed(state(1002.0, ss=(1000.0, 8.0), tc=None, ss_act=1))), 2)

    # the game RESETS Shield Slam's cooldown while the GCD from another cast is
    # running: the API reports the GCD for Shield Slam (isActive true)
    feed(state(1002.0, ss=(1002.0, 1.35), tc=None, ss_act=1))
    check("reset during GCD: still remembered (GCD)", r.cooldown_remaining(state(1002.0), 1) > 1.0, True)
    # GCD over: the game now reports no cooldown at all and isActive false
    feed(state(1003.4, ss=None, tc=None, ss_act=0))
    check("reset: cooldown cleared once the game says ready", r.cooldown_remaining(state(1003.4), 1), 0.0)
    check("reset: Shield Slam chosen again", chosen(feed(state(1003.4, ss=None, tc=None, ss_act=0))), 1)

    # a plain reset with no GCD in the way clears at once
    r.CD_EXPIRY.clear(); r.ZERO_SINCE.clear()
    feed(state(2000.0, ss=(2000.0, 8.0), ss_act=1))
    feed(state(2001.0, ss=None, ss_act=0))
    check("plain reset clears at once", r.cooldown_remaining(state(2001.0), 1), 0.0)

    # a single odd 0/0 sample with isActive still true does not clear a running
    # cooldown; a real cooldown sample right after wins
    r.CD_EXPIRY.clear(); r.ZERO_SINCE.clear()
    feed(state(3000.0, ss=(3000.0, 8.0), ss_act=1))
    feed(state(3001.0, ss=None, ss_act=1))
    check("one 0/0 sample ignored", r.cooldown_remaining(state(3001.0), 1) > 5.0, True)
    feed(state(3001.05, ss=(3000.0, 8.0), ss_act=1))
    check("real cooldown sample restores it", abs(r.cooldown_remaining(state(3001.05), 1) - 6.95) < 0.01, True)
    # 0/0 held for ZERO_RESET_SECS with isActive true is taken as a reset
    feed(state(3002.0, ss=None, ss_act=1))
    feed(state(3002.1, ss=None, ss_act=1))
    check("still held: not yet", r.cooldown_remaining(state(3002.1), 1) > 5.0, True)
    feed(state(3002.2, ss=None, ss_act=1))
    check("0/0 held past ZERO_RESET_SECS clears", r.cooldown_remaining(state(3002.2), 1), 0.0)

    # no reset: the cooldown simply runs out
    r.CD_EXPIRY.clear(); r.ZERO_SINCE.clear()
    feed(state(4000.0, ss=(4000.0, 8.0), ss_act=1))
    feed(state(4008.1, ss=None, ss_act=0))
    check("expired cooldown clears", r.cooldown_remaining(state(4008.1), 1), 0.0)

    # a GCD-length sample never shrinks a running cooldown
    r.CD_EXPIRY.clear(); r.ZERO_SINCE.clear()
    feed(state(5000.0, ss=(5000.0, 8.0), ss_act=1))
    feed(state(5001.0, ss=(5001.0, 1.35), ss_act=1))
    check("GCD sample keeps the real cooldown", round(r.cooldown_remaining(state(5001.0), 1), 1), 7.0)

    # a new real cooldown (new start time) replaces the old one
    feed(state(5002.0, ss=(5002.0, 8.0), ss_act=1))
    check("new cast replaces the cooldown", round(r.cooldown_remaining(state(5002.0), 1), 1), 8.0)

    if FAILS:
        for f in FAILS:
            print("FAIL " + f)
        return 1
    print("ok   cooldown tracking: %d assertions passed" % COUNT[0])
    return 0


if __name__ == "__main__":
    sys.exit(main())
