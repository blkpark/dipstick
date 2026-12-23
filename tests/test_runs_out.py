"""The run-out estimate: only when it beats the reset, and per pool."""
import datetime, importlib.machinery, importlib.util, os, pathlib, sqlite3, sys
sys.dont_write_bytecode = True
os.environ['DIPSTICK_LANG'] = 'en'
ROOT = pathlib.Path(__file__).resolve().parents[1]
loader = importlib.machinery.SourceFileLoader('dip', str(ROOT / 'tools/dipstick'))
dip = importlib.util.module_from_spec(importlib.util.spec_from_loader('dip', loader))
loader.exec_module(dip)
db = sqlite3.connect(':memory:')
db.executescript(dip.SCHEMA)
dip.now = datetime.datetime(2026, 3, 4, 12, 0)


def window(left, resets_h, minutes=10080, state='GO'):
    return {'name': 'week', 'remaining': left, 'minutes': minutes, 'verdict': (state, ''),
            'resets': dip.now + datetime.timedelta(hours=resets_h) if resets_h else None}


def spend(key, per_hour, left, hours=20):
    for h in range(hours, -1, -1):
        db.execute("INSERT INTO samples(taken_at,sub,window,remaining,resets_at) VALUES(?,?,?,?,NULL)",
                   ((dip.now - datetime.timedelta(hours=h)).isoformat(timespec='seconds'), 'S', key, left + per_hour * h))


spend('week', 2, 20)                                    # 2 %p an hour, 20 left: ten hours
at = dip.runs_out(db, 'S', None, window(20, 72))
assert at == datetime.datetime(2026, 3, 4, 22, 0), at
assert dip.runs_out(db, 'S', None, window(20, 9)) is None       # resets first
assert dip.runs_out(db, 'S', None, window(20, None)) is None
assert dip.runs_out(db, 'S', None, window(0, 72)) is None
assert dip.runs_out(db, 'S', None, window(20, 72, state='STALE')) is None
# Another pool's window of the same name is a separate history.
spend('A · week', 0, 100)
spend('B · week', 0, 70)
assert dip.runs_out(db, 'S', 'A', window(100, 100)) is None
assert dip.runs_out(db, 'S', 'B', window(70, 100)) is None
dip.LANG = 'ko'
assert dip.runs_out_text(at) == '이 속도면 오늘 22시쯤 소진'
assert dip.runs_out_text(dip.now + datetime.timedelta(hours=11, minutes=40)) == '이 속도면 내일 0시쯤 소진'
assert dip.runs_out_text(dip.now + datetime.timedelta(days=3)) == '이 속도면 03-07(토)쯤 소진'
dip.LANG = 'en'
assert dip.runs_out_text(at) == 'At this rate, empty today around 22:00'
assert dip.runs_out_text(None) is None
print('ok')
