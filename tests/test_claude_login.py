#!/usr/bin/env python3
"""When the card asks for a new sign-in, and when it stops asking.
Run it directly — `python3 tests/test_claude_login.py`. No keychain, no network.
"""
import importlib.machinery
import importlib.util
import io
import os
import sqlite3
import sys
import time
import urllib.error

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_loader(
    "dipstick", importlib.machinery.SourceFileLoader("dipstick", os.path.join(ROOT, "tools/dipstick")))
dip = importlib.util.module_from_spec(spec)
sys.modules["dipstick"] = dip
spec.loader.exec_module(dip)

HOME = os.path.expanduser("~/.claude")
MS = int(time.time() * 1000)
db = sqlite3.connect(":memory:")
db.executescript(dip.SCHEMA)
dip.claude_account = lambda *a: "me@example.com"
dip.claude_propagate = lambda cred: None
calls, answer, oauth = [], {}, {}


def urlopen(req, timeout=0):
    calls.append(req.full_url)
    r = answer["token" if req.full_url == dip.CLAUDE_TOKEN_URL else "usage"]
    if isinstance(r, int):
        raise urllib.error.HTTPError(req.full_url, r, "x", {}, io.BytesIO(b""))
    return io.BytesIO(r)


dip.urllib.request.urlopen = urlopen
dip.claude_credentials = lambda *a: ({"oauth": dict(oauth), "doc": {}, "stores": []}, "")
USAGE = b'{"seven_day": {"utilization": 10, "resets_at": "2099-01-01T00:00:00+00:00"}}'


def row(**o):
    oauth.clear()
    oauth.update({"accessToken": "a", "refreshToken": "r1", "subscriptionType": "max", **o})
    calls.clear()
    return dip.claude_install_rows(db, HOME, [])[0]


# Live login, far from running out: nothing to say.
answer.update(usage=USAGE, token=400)
r = row(expiresAt=MS + 3600_000, refreshTokenExpiresAt=MS + 20 * 86400_000)
assert r["login"]["needed"] is False and r["login"]["daysLeft"] is None

# About to run out: say so while it still works.
r = row(expiresAt=MS + 3600_000, refreshTokenExpiresAt=MS + int(2.5 * 86400_000))
assert r["login"]["needed"] is False and r["login"]["daysLeft"] == 2

# A server hiccup is not a dead login.
answer["token"] = 503
assert row(expiresAt=MS - 1000)["login"]["needed"] is False

# Refused: a login is needed, the last figure stays, and it is not asked again.
answer["token"] = 400
r = row(expiresAt=MS - 1000)
assert r["login"]["needed"] and r["windows"] and calls == [dip.CLAUDE_TOKEN_URL]
assert row(expiresAt=MS - 1000)["login"]["needed"] and calls == []

# A new login clears it at once.
r = row(refreshToken="r2", expiresAt=MS + 3600_000, refreshTokenExpiresAt=MS + 28 * 86400_000)
assert r["login"]["needed"] is False

# A second install signs in to its own directory.
assert dip.claude_login("/x/my dir", None, "")["command"] == "CLAUDE_CONFIG_DIR='/x/my dir' claude auth login"
print("ok")
