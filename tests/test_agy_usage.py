#!/usr/bin/env python3
"""Antigravity quota from `agy usage --json`, run against a fake agy.
Run it directly — `python3 tests/test_agy_usage.py`.
"""
import importlib.machinery
import importlib.util
import json
import os
import sqlite3
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_loader(
    "dipstick", importlib.machinery.SourceFileLoader("dipstick", os.path.join(ROOT, "tools/dipstick")))
dip = importlib.util.module_from_spec(spec)
sys.modules["dipstick"] = dip
spec.loader.exec_module(dip)

REPORT = {"command": {"name": "usage", "data": {"groups": [
    {"name": "Gemini Models", "buckets": [
        {"window": "weekly", "name": "Weekly", "remaining_fraction": 0.25, "reset_time": "2099-01-01T00:00:00Z"},
        {"window": "5h", "name": "Five Hour", "remaining_fraction": 1}]}]}}}

with tempfile.TemporaryDirectory() as tmp:
    exe = os.path.join(tmp, "agy")

    def fake(body):
        with open(exe, "w") as fh:
            fh.write("#!/bin/sh\n" + body)
        os.chmod(exe, 0o755)

    dip.AGY_BIN_CANDIDATES = [exe]
    dip.AGY_LOG = os.path.join(tmp, "cli.log")
    with open(dip.AGY_LOG, "w") as fh:
        fh.write("I server_oauth.go:382] applyAuthResult: email=me@example.com, authMethod=consumer\n")
    db = sqlite3.connect(":memory:")
    db.executescript(dip.SCHEMA)

    fake("cat <<'EOF'\n" + json.dumps(REPORT) + "\nEOF\n")
    row, = dip.agy_rows(db)
    assert row["account"] == "me@example.com"
    assert [w["remaining"] for w in row["windows"]] == [25.0, 100.0]
    assert row["windows"][1]["resets"] is None, "an untouched bucket has no reset time"

    # Past the TTL a failing CLI keeps the last reading, with a reason.
    db.execute("UPDATE apicache SET fetched_at = fetched_at - 36000")
    fake("echo 'not signed in'; exit 1\n")
    row, = dip.agy_rows(db)
    assert row["windows"][0]["remaining"] == 25.0 and row["windows"][0]["verdict"][0] == "STALE"
    assert row["note"]

    # A hung CLI is cut off, not waited for.
    dip.AGY_TIMEOUT = 1
    fake("sleep 30\n")
    row, = dip.agy_rows(db)
    assert row["windows"][0]["verdict"][0] == "STALE"

print("ok")
