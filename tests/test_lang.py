"""The history must read the same whichever language it was written in."""
import importlib.machinery, importlib.util, os, sqlite3
path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools", "dipstick")
spec = importlib.util.spec_from_loader("dip", importlib.machinery.SourceFileLoader("dip", path))
dip = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dip)

keys = {}
for lang in ("ko", "en"):
    dip.LANG = lang
    keys[lang] = [dip.sample_key(None, {"name": dip.window_label(m)}) for m in (300, 1440, 10080, 20160)]
    keys[lang] += [dip.sample_key(g(), {"name": w()}) for g in dip.AGY_GROUP.values() for w in dip.AGY_WINDOW.values()]
    keys[lang].append(dip.sample_key(None, {"name": "Fable · " + dip.window_label(10080)}))
assert keys["ko"] == keys["en"], keys
assert keys["ko"][0] == "5시간 창" and keys["ko"][2] == "7일 창"      # what is already on disk

db = sqlite3.connect(":memory:")
db.execute("CREATE TABLE samples(window TEXT)")
db.executemany("INSERT INTO samples VALUES(?)", [("7-day window",), ("Gemini models · 5-hour window",), ("7일 창",)])
dip.rename_samples(db)
assert sorted(db.execute("SELECT window FROM samples")) == [("7일 창",), ("7일 창",), ("Gemini 계열 · 5시간 창",)]

dip.LANG = "ko"
assert dip.shown_name("Fable · 7일 창") == "Fable · 7일 한도"
print("ok")
