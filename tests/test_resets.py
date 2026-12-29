#!/usr/bin/env python3
"""Past resets, found in the recorded readings.
Run it directly: `python3 tests/test_resets.py`.

What must not count: one odd answer from a server, another account taking the
name over, and two pools that used to be filed under one window name.
"""
import datetime
import importlib.machinery
import importlib.util
import os
import sqlite3
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_loader(
    "dipstick", importlib.machinery.SourceFileLoader("dipstick", os.path.join(ROOT, "tools/dipstick")))
dip = importlib.util.module_from_spec(spec)
sys.modules["dipstick"] = dip
spec.loader.exec_module(dip)
dip.LANG = "ko"

t0 = dip.now.replace(microsecond=0) - datetime.timedelta(days=10)
at = lambda h: (t0 + datetime.timedelta(hours=h)).isoformat(timespec="seconds")


def kinds(*samples, **more):
    return [e["kind"] for e in dip.find_resets([(at(h), left, at(due)) for h, left, due in samples], **more)]


assert kinds((0, 5, 1), (2, 100, 169), (3, 99, 169)) == ["due"]
early = [(0, 40, 100), (1, 100, 169), (2, 99, 169)]
assert kinds(*early) == ["early"]
assert kinds(*early, used=[at(1)], counted=at(-5)) == ["credit"]
assert kinds(*early, used=[at(-3)], counted=at(-5)) == ["auto"]
assert kinds(*early, switched=at(1)) == [], "another account's meter"
assert kinds((0, 0, 100), (1, 36, 100), (2, 35, 100)) == ["part"]
assert kinds((0, 40, 100), (1, 100, 100), (2, 40, 100)) == [], "one odd answer"
assert kinds((0, 40, 100), (1, 42, 100), (2, 41, 100)) == [], "rounding"

db = sqlite3.connect(":memory:")
db.executescript(dip.SCHEMA)


def put(window, *samples):
    db.executemany("INSERT INTO samples(taken_at,sub,window,remaining,resets_at) VALUES(?,?,?,?,?)",
                   [(at(h), "Codex Pro", window, left, at(due)) for h, left, due in samples])


row = {"sub": "Codex Pro", "account": "a@example.com", "resets_held": [{}, {}]}
put("7일 창", *early)
put("Fable · 7일 창", *early)
put("5시간 창", *early)
put("월 창", (0, 100, 200), (0, 20, 200), (1, 20, 200), (1, 100, 200), (2, 100, 200), (2, 20, 200))
dip.record_resets(db, [row])
dip.record_resets(db, [row])
past = dip.reset_history(db, "Codex Pro", dip.account_id("a@example.com"))
assert len(past) == 1 and [p["window"] for p in past[0]["parts"]] == ["7일 창", "Fable · 7일 창"], past
line = dip.reset_row(past[0])
assert line["when"] == "조기 4일 빨리 · 40% → 100%", line
assert not db.execute("SELECT 1 FROM resets WHERE account LIKE '%@%'").fetchone()

# One found from now on belongs to its account, and survives the 30-day samples.
put("7일 창", (3, 50, 169), (4, 100, 172), (5, 98, 172))
dip.record_resets(db, [dict(row, resets_held=[{}])])
db.execute("DELETE FROM samples")
assert len(dip.reset_history(db, "Codex Pro", dip.account_id("a@example.com"))) == 2
assert len(dip.reset_history(db, "Codex Pro", dip.account_id("b@example.com"))) == 1
fold = dip.facts(db, "Codex Pro", [dict(row, resets_held=None)])
assert [f["fold"] for f in fold if f["icon"] == "history"] == [True], fold

# Used, run out, granted, and another account: only the first is a use.
day = lambda h: {"expires": t0 + datetime.timedelta(hours=h)}
count = lambda h, *held, switched="": dip.count_held(db, "X", list(held), at(h), switched)["used"]
assert count(0, day(5), day(50)) == []
assert count(1, day(50)) == [at(1)]
assert count(51) == [at(1)], "ran out"
assert count(52, day(99), {"expires": None}) == [at(1)]
assert count(53, day(99)) == [at(1), at(53)]
assert count(54, switched=at(54)) == []
assert dip.count_held(db, "Claude Max", None, at(1), "") == {}
print("ok")
