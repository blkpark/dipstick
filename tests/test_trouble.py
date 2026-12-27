#!/usr/bin/env python3
"""A card whose figures stopped moving must say so, and say what helps. Run it
directly — `python3 tests/test_trouble.py`.

The failure this guards: every reader falls back to its last good value, so a
signed-out subscription looked exactly like a healthy one.
"""
import base64
import importlib.machinery
import importlib.util
import json
import os
import sqlite3
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_loader(
    "dipstick", importlib.machinery.SourceFileLoader("dipstick", os.path.join(ROOT, "tools/dipstick")))
dip = importlib.util.module_from_spec(spec)
sys.modules["dipstick"] = dip
spec.loader.exec_module(dip)
dip.LANG = "en"

# One missed reading is not news; a sign-out always is.
assert dip.trouble("x", 60) is None
assert "Not updating (x)" in dip.trouble("x", 3600) and "1h ago" in dip.trouble("x", 3600)
assert "Signed out" in dip.trouble("x", 60, login=True)
assert dip.trouble("x", None)

tmp = tempfile.mkdtemp()


def script(name, body):
    path = os.path.join(tmp, name)
    with open(path, "w") as fh:
        fh.write("#!/bin/sh\n" + body)
    os.chmod(path, 0o755)
    return path


def store():
    db = sqlite3.connect(":memory:")
    db.executescript(dip.SCHEMA)
    return db


# Codex: the error reply tells a sign-out from a server that is merely down.
def codex(message):
    reply = json.dumps({"id": 2, "error": {"code": -32600, "message": message}})
    return script("codex", "read a; read b\necho '%s'\nsleep 1\n" % reply)


home = os.path.join(tmp, "home it's")
os.makedirs(home)
assert dip._codex_rpc_read(home, codex("codex account authentication required to read rate limits")) == (None, "login")
assert dip._codex_rpc_read(home, codex("GET x failed: 401 Unauthorized"))[1] == "login"
assert dip._codex_rpc_read(home, codex("GET x failed: 503"))[1] not in ("", "login")

claims = {"email": "you@example.com", "https://api.openai.com/auth": {
    "chatgpt_plan_type": "pro", "chatgpt_account_id": "acct"}}
body = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")
with open(os.path.join(home, "auth.json"), "w") as fh:
    json.dump({"tokens": {"id_token": "a." + body + ".c"}}, fh)
dip.CODEX_HOME_GLOBS = [home]
dip.codex_bin = lambda: codex("codex account authentication required to read rate limits")
rows = dip.codex_live_rows(store(), {})[0]
assert len(rows) == 1 and rows[0]["login"]["needed"] and "Signed out" in rows[0]["problem"], rows
assert rows[0]["login"]["command"].startswith("CODEX_HOME='") and rows[0]["login"]["command"].endswith(" codex login")

# Antigravity: its own status command decides, never a failure to answer.
db = store()
db.execute("INSERT INTO apicache(key,fetched_at,body) VALUES('agy_quota',?,?)",
           (time.time() - 7200, json.dumps({})))
out = script("agy-out", "echo \"Error: not signed in; run 'agy login'\" >&2; exit 1\n")
broken = script("agy-broken", "echo boom >&2; exit 1\n")
assert dip._agy_signed_out(out) and not dip._agy_signed_out(broken)
assert not dip._agy_signed_out(os.path.join(tmp, "missing"))

print("ok")
