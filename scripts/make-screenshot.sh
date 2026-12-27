#!/bin/sh
# Regenerates assets/screenshot.png: the app renders its own status-bar images,
# main panel and CPU panel via `--snapshot`, then they are composited into a Mac menu-bar frame. Takes over five minutes, so the
# history graph is a real one. Subscriptions and figures are made up below: real
# usage and credit do not belong in a public picture; WARMUP=0 for a quick look. No screen-recording or
# accessibility permission involved.
set -e
cd "$(dirname "$0")/.."

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

./scripts/bundle.sh >/dev/null
# Only the wording comes from the live CLI; every subscription is replaced.
python3 tools/dipstick --json | python3 -c '
import json, sys
d = json.load(sys.stdin)
def win(name, left, mins, resets, why, state="GO", binds=False, pool=None, out=None):
    return dict(name=name, pool=pool, remaining=left, minutes=mins, resetsIn=resets, resetsAt=None,
                why=why, state=state, binds=binds, imminent=False, runsOut=out)
def sub(name, wins, main=False, credit=None):
    return dict(sub=name, key=name.lower().replace(" ", "-"), account=name, isMain=main, selectable=name != "Antigravity",
                windows=wins, note="", credits=credit)
week, five = 10080, 300
d["subscriptions"] = [
    sub("Claude Max", [win("5시간 한도", 82, five, "3시간 10분 후", "고르게 쓸 때보다 19%p 더 남음"),
                       win("7일 한도", 64, week, "3일 5시간 후", "고르게 쓸 때보다 18%p 더 남음", binds=True)], main=True),
    sub("Codex Pro", [win("7일 한도", 28, week, "4일 2시간 후", "고르게 쓸 때보다 30%p 더 씀", "LOW", True,
                          out="이 속도면 내일 15시쯤 소진")],
        credit=dict(enabled=True, remaining=1000, text="크레딧 잔여 1,000 · 오늘 0.00 · 이번 주 0.00")),
    sub("Antigravity", [win("7일 한도", 71, week, "2일 8시간 후", "고르게 쓸 때보다 38%p 더 남음", binds=True, pool="Gemini 계열"),
                        win("5시간 한도", 95, five, "4시간 30분 후", "거의 그대로 남음", pool="Gemini 계열"),
                        win("7일 한도", 100, week, "", "여유", pool="Claude·GPT 계열")])]
d.update(main="Claude Max", mainMode="weighted", barWindow="binds", nextLaunch="Claude Max", runningCodex=[], lang="ko")
json.dump(d, sys.stdout)' > "$WORK/demo.json"
DIPSTICK_DEMO="$WORK/demo.json" DIPSTICK_WARMUP="${WARMUP:-300}" ./build/Dipstick.app/Contents/MacOS/Dipstick --snapshot "$WORK"

python3 - "$WORK" <<'PY'
import base64, struct, sys, os

work = sys.argv[1]

def load(p):
    d = open(os.path.join(work, p), 'rb').read()
    w, h = struct.unpack('>II', d[16:24])
    return w, h, base64.b64encode(d).decode()

bw, bh, b64bar = load('bar.png')
pw, ph, b64panel = load('panel.png')
cw, ch, b64cpu = load('system-cpu.png')
S = 2
barW, barH = bw // S, bh // S
panW, panH = pw // S, ph // S
cpuW, cpuH = cw // S, ch // S

menuH, margin = 25, 28
H = max(menuH + 10 + max(panH, cpuH) + 46, margin * 2 + cpuW + 24 + panW)
W = H                          # square: qlmanage crops any other aspect

itemX = W - margin - 150 - barW
panX = W - margin - panW       # flush right: the CPU panel needs the rest
panY = menuH + 10
cpuX = panX - 24 - cpuW

# The strip of this Mac's gauges, just left of the quota; its panel hangs from
# the first gauge.
w, h, b = load('bar-system.png')
w, h = w // S, h // S
x = itemX - 8 - w
cpuMid = x + 22
cpuX = min(cpuX, cpuMid - 20)
sysbar = f'<image x="{x}" y="{(menuH-h)/2:.1f}" width="{w}" height="{h}" href="data:image/png;base64,{b}"/>'

svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W*S}" height="{H*S}" viewBox="0 0 {W} {H}">
 <defs>
  <linearGradient id="desk" x1="0" y1="0" x2="1" y2="1">
   <stop offset="0" stop-color="#232837"/><stop offset="0.55" stop-color="#181c26"/><stop offset="1" stop-color="#10121a"/>
  </linearGradient>
  <clipPath id="panclip"><rect x="{panX}" y="{panY}" width="{panW}" height="{panH}" rx="12"/></clipPath>
  <clipPath id="cpuclip"><rect x="{cpuX}" y="{panY}" width="{cpuW}" height="{cpuH}" rx="12"/></clipPath>
  <filter id="shadow" x="-20%" y="-20%" width="140%" height="140%">
   <feDropShadow dx="0" dy="10" stdDeviation="18" flood-color="#000" flood-opacity="0.55"/>
  </filter>
 </defs>
 <rect width="{W}" height="{H}" fill="url(#desk)"/>
 <rect width="{W}" height="{menuH}" fill="#1c1d22" fill-opacity="0.92"/>
 <rect y="{menuH}" width="{W}" height="0.5" fill="#000" fill-opacity="0.4"/>
 <image x="{itemX}" y="{(menuH-barH)/2:.1f}" width="{barW}" height="{barH}" href="data:image/png;base64,{b64bar}"/>
 {sysbar}
 <path d="M {cpuMid-8},{panY} l 8,-7 l 8,7 z" fill="#2a2b31" filter="url(#shadow)"/>
 <g filter="url(#shadow)"><rect x="{cpuX}" y="{panY}" width="{cpuW}" height="{cpuH}" rx="12" fill="#2a2b31"/></g>
 <image x="{cpuX}" y="{panY}" width="{cpuW}" height="{cpuH}" href="data:image/png;base64,{b64cpu}" clip-path="url(#cpuclip)"/>
 <rect x="{cpuX+0.5}" y="{panY+0.5}" width="{cpuW-1}" height="{cpuH-1}" rx="11.5" fill="none" stroke="#ffffff" stroke-opacity="0.09"/>
 <g fill="#d8d8dc" fill-opacity="0.85">
  <g transform="translate({W-margin-118},{menuH/2})">
   <path d="M0,2 a10,10 0 0 1 14,0 l-2,2 a7,7 0 0 0 -10,0 z M3,5 a6,6 0 0 1 8,0 l-2,2 a3,3 0 0 0 -4,0 z M6,8 a2,2 0 0 1 2,0 l-1,1.4 z" transform="translate(-7,-5)"/>
  </g>
  <text x="{W-margin-72}" y="{menuH/2+4}" font-family="-apple-system, 'Helvetica Neue'" font-size="11.5" font-weight="500">Wed 4:20 PM</text>
 </g>
 <path d="M {itemX+barW/2-8},{panY} l 8,-7 l 8,7 z" fill="#2a2b31" filter="url(#shadow)"/>
 <g filter="url(#shadow)"><rect x="{panX}" y="{panY}" width="{panW}" height="{panH}" rx="12" fill="#2a2b31"/></g>
 <image x="{panX}" y="{panY}" width="{panW}" height="{panH}" href="data:image/png;base64,{b64panel}" clip-path="url(#panclip)"/>
 <rect x="{panX+0.5}" y="{panY+0.5}" width="{panW-1}" height="{panH-1}" rx="11.5" fill="none" stroke="#ffffff" stroke-opacity="0.09"/>
</svg>'''
open(os.path.join(work, 'screenshot.svg'), 'w').write(svg)
PY

qlmanage -t -s 1440 -o "$WORK" "$WORK/screenshot.svg" >/dev/null 2>&1
[ -f "$WORK/screenshot.svg.png" ] || { echo "qlmanage produced nothing" >&2; exit 1; }
cp "$WORK/screenshot.svg.png" assets/screenshot.png
echo "wrote assets/screenshot.png ($(du -h assets/screenshot.png | cut -f1))"
