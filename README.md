<img src="assets/logo.svg" width="72" align="right" alt="">

# dipstick

*[한국어 README](README_KOR.md)*

Which account should the next job burn? dipstick reads every AI coding
subscription on the machine and answers that — in a menu bar, on the command
line, and to your agents over MCP.

Claude Code, Codex and Antigravity each meter you on rolling windows, each shows
it somewhere different, and none of them answers the two questions that matter
before a long job: *which one has room, and if none does, when does it come
back?* Run more than one account and the second question turns into the first —
somebody has to pick the pool every launch rides, and doing it by feel means one
subscription runs dry while another idles. dipstick reads all three vendors in
one place and keeps a standing answer: `$(dipstick --main-cmd)` in front of any
command launches it on whichever account the numbers say should take it.

How that account is chosen is the actual product. **weighted** spends by *pace* —
not the raw percentage, but how far each pool sits ahead of an even burn toward
its reset, so a 40% the day before a reset outranks a 94% the hour after one.
**pinned** ignores the math and concentrates every launch on one subscription
until you say otherwise. Details in
[Pace, and how the launch target is chosen](#pace-and-how-the-launch-target-is-chosen).

**It runs on its own.** No orchestrator, no daemon, no packages — Orca and
friends are optional, and dipstick composes with them if you already run one
([With Orca](#with-orca-or-any-multi-account-wrapper)).

<img src="assets/screenshot.png" width="620" alt="Menu bar with system gauges and three subscriptions; below, the CPU panel and the subscription panel">

Each subscription read at once, each with its own login. The bar carries one
figure apiece; the panel opens on click with every window, the pace surplus, the
reserve floor, credits and which pool the next launch would ride.

**It never sends a prompt to a model.** Asking a model "how much do I have left"
would open a fresh rate-limit window — the opposite of what a gauge should do. So
every reading is either a passive file read or a metering endpoint that costs no
quota.

## What it reads

| Subscription | Source | Cost |
|---|---|---|
| Codex | `account/rateLimits/read` on the CLI's own `app-server`, per account; session rollouts as fallback and for token history | none — local RPC |
| Claude Code | `GET /api/oauth/usage`, the endpoint the CLI itself uses | none — metering only |
| Antigravity | `agy usage --json`, the CLI's own quota report (agy 1.6+, signed in); the last reading is kept when it fails | none — no model call |
| OpenCode | OpenRouter key metering endpoint + read-only local Zen message history | none — metering/files |
| ZCode (Z.ai GLM coding plan) | the entitlement snapshot the app caches in its Local Storage | none — local file |

Codex rollouts can run to several GB, so parses are cached by inode; after the
first run a refresh takes about a second.

## What you need

macOS 13+ and Python 3.9+ (the system one is fine). No packages, no daemon, no
orchestrator — dipstick reads whatever is installed and skips the rest:

| You use | dipstick reads | If absent |
|---|---|---|
| Claude Code | its OAuth usage endpoint (login keychain) | card simply not shown |
| Codex CLI | its `app-server` (and `~/.codex` session rollouts) | 〃 |
| Antigravity | `agy usage` | 〃 |
| ZCode | the app's cached entitlement snapshot | 〃 |
| OpenCode | local auth and message database | 〃 |

Any one of them is enough.

## Several accounts of the same tool

Two subscriptions of the same vendor share one gauge, and a launch rides
whichever has room. Claude Code has no profile switcher; it keeps everything
under a directory named by an environment variable, so a second account is a
second directory. Codex is the exception: it is one account per person, so
dipstick shows and launches on exactly one
([below](#pace-and-how-the-launch-target-is-chosen)).

**Claude Code** — `CLAUDE_CONFIG_DIR` names the directory. The login does not live in
the directory but in the login keychain, under an entry named for it
(`Claude Code-credentials-<first 8 hex of sha256 of the absolute path>`), so
each config dir gets its own session rather than overwriting the last:

```sh
CLAUDE_CONFIG_DIR=~/.claude-work claude          # first run asks you to log in
alias claude-work='CLAUDE_CONFIG_DIR=~/.claude-work claude'
```

dipstick finds these on its own: `~/.claude` and any sibling `~/.claude-*`. A home kept somewhere else is named in the config
file, and nothing else changes:

```json
{ "claude_homes": ["~/work/claude-config"] }
```

Each account then shows as its own card with its own account line, and
`--main-cmd` names the home of whichever one it picked, so the launch rides that
account rather than the default one.

### With Orca (or any multi-account wrapper)

dipstick needs no orchestrator — but if you already run one, the two compose
cleanly because they hold opposite ends of the job: the wrapper owns *launching*
into many accounts, dipstick owns *metering* them.

Orca is the case it was built alongside. Orca keeps its Codex login under its
own home (`codex-accounts/*/home`) and its Claude login in a managed keychain
entry — dipstick reads both automatically. In the other direction,
`$(dipstick --main-cmd)` drops into any command Orca (or a plain shell) runs, so
the wrapper launches into whichever account the gauge says has room. Same shape
for any other wrapper: point `claude_homes` at wherever it keeps its accounts.

## Install

Needs an Apple silicon Mac with macOS 13 or later.

**Easiest: one line.** Open Terminal, paste this, press Return:

```sh
curl -fsSL https://raw.githubusercontent.com/blkpark/dipstick/main/install.sh | sh
```

It installs the app and the `dipstick` command and opens the app. No administrator password,
and the download is checked against the SHA-256 GitHub publishes. Like any `curl | sh`, it
asks you to trust this repository: an app fetched this way is not checked by Apple.
[Read the script](install.sh) first if you like. The app updates itself from then on.

**Without Terminal.** Get the DMG from [the latest release](https://github.com/blkpark/dipstick/releases/latest), open
it and drag Dipstick into Applications. The app is not registered with Apple, so macOS stops
it the first time:

<img src="assets/first-open-en.png" width="640" alt="1. Press Done. 2. System Settings, Privacy and Security, Open Anyway. 3. Open Anyway again and your password.">

**With Homebrew.** The first launch needs the same three steps.

```sh
brew tap blkpark/dipstick https://github.com/blkpark/dipstick
brew install --cask blkpark/dipstick/dipstick
```

**From source:**

```sh
git clone https://github.com/blkpark/dipstick.git && cd dipstick
install -m 755 tools/dipstick ~/.local/bin/dipstick     # CLI
./scripts/bundle.sh && cp -R build/Dipstick.app /Applications/   # menu bar app
./scripts/install-login.sh    # optional: start at login (--remove to undo)
```

Reading the Claude figure needs its OAuth token, which lives in your login
keychain, so the first run raises a macOS access prompt. The token is used to
call Anthropic's own usage endpoint and is never stored or sent anywhere else.
When the token has expired, dipstick renews it through the same OAuth refresh
flow the CLI uses and writes the result back to the same keychain entry — the
whole entry, so nothing else stored in it is lost, and every reader picks up
the same token instead of racing over rotations. The same login often lives in
several stores at once — the CLI's entry, its per-directory entry, a wrapper's
managed copy, `~/.claude/.credentials.json` — so dipstick reads whichever holds
the latest token, and once a token is proven live it is also handed to any
sibling store still holding an expired one. That matters when a wrapper restores
its own snapshot over the others: if the snapshot is older than the last
rotation, its refresh token is already dead, and without the hand-off every
reader would be logged out again after each restore. If a refresh does fail,
the last good reading stays on the card, graded STALE, with the reason beside
it.

**When a card stops updating.** Each subscription is watched on its own. One
that has had no fresh reading for 15 minutes gets a warning triangle in the menu
bar, dimmed figures, and a line on its card saying why and how old they are. One
that is signed out says *sign in* in the menu bar at once, sends a notification,
and its card gets a button that runs that vendor's own sign-in in Terminal
(`claude auth login`, `codex login` or `agy login`). Finish it there or anywhere
else and the card goes live by itself. For Claude you are also told three days
ahead.

## Use

```sh
dipstick                    # text report
dipstick --serve            # optional live web UI on 127.0.0.1:8787, click to set main
dipstick --html out.html    # self-contained page, no server
dipstick --json             # machine-readable snapshot
dipstick --set-main claude-max   # or any key from --json, or "auto"
dipstick --main-cmd         # launch prefix for whatever is main right now
dipstick --lang ko|en       # Korean or English (the web UI has a switch)
dipstick --statusline       # one line for a shell prompt or tmux bar
```

`--statusline` prints one line — per subscription, the window the menu bar
leads with, the main starred, colour only on LOW/BLOCKED, `%?` when the reading
is stale:

```
ProLite* 100% | Max 47% | Pro 97%
```

A run takes about a second (it refreshes the gauge), so wire it to something
that polls rather than something that blocks: `status-interval 15` in tmux, or
an async prompt segment. Piped output drops colour automatically (`--no-color`
forces it).

`--main-cmd` is the point of the "main" setting. Pick a subscription once, then
let your launch command ask which one to use instead of hardcoding it:

```sh
$(dipstick --main-cmd) "$(cat prompt.txt)"
# -> env CODEX_HOME="…/codex-accounts/…/home" codex "$(cat prompt.txt)"
```

## This Mac, too

CPU, GPU, GPU memory, RAM, disk, network and battery sit together in one
strip in the menu bar, each with a level that fills with use: green, yellow from 80%,
red from 95%. The quota has its own shaded plate, and counts what is *left*. A whole
gauge or column turning orange or red means there is something to act on: a disk past
90%, memory pressure, a low battery, a quota running short, or a CPU, GPU or RAM
at 95% or more. Click a gauge for its
panel: history (5 minutes, 1 hour, 24 hours), details and the busiest processes;
tabs lead to every gauge, in the menu bar or not. In [Settings](#settings), choose which gauges show and in
what order; CPU, RAM, SSD and NET start on.

| | Panel shows |
|---|---|
| CPU | system/user split, each core, efficiency and performance clocks, temperature, load |
| RAM | app, wired, compressed, swap, the kernel's own pressure level |
| SSD | free space, read/write rate, totals since start-up, temperature |
| NET | up/down rate, totals since start-up, latency, connectivity, addresses |
| GMEM | memory the GPU is using against the ceiling macOS recommends, and what is left of RAM |
| GPU, BAT | use and temperature; charge, health and cycles |

- Changes show themselves. A quota that moved turns blue in the menu bar for a few
  seconds, with the difference beside it; the panel marks how far each one moved since
  you last looked. A gauge blinks when it turns yellow or red, at most once a minute.
  With Reduce Motion on, nothing moves or blinks.
- Disk space counts what is free now. Finder and some monitors add what macOS
  could purge, so they show more.
- Apple silicon has no separate video memory. GMEM is the share of RAM the GPU
  is working in, which is what a local model fills. The ceiling is not reserved:
  with little RAM free, less will fit. It does not appear on Macs with a separate
  graphics card.
- Logos come from the vendors' apps installed on your Mac; dipstick ships none, and
  shows a plain symbol where the app is missing.
- Items that are off are not read at all, and nothing is read while the display
  sleeps, so graphs only count time the screen was on.
- Graphs live in memory and start over when the app restarts.
- Temperature and clock come from interfaces Apple does not document. Where a
  chip or macOS version lacks them, the figure is a dash. The clock and the
  chip temperatures are Apple silicon only.
- While NET is on, dipstick opens a TCP connection to `1.1.1.1` (Cloudflare)
  every thirty seconds to time it, and opening the NET panel asks the same host for
  your public IP. Turn NET off and neither happens. Nothing else is sent.

## Alerts

The app posts a macOS notification when a subscription's constraining window
*crosses* into LOW/BLOCKED — and, the one people actually wait for, when it
recovers. Transitions only: launching into an already-low pool stays quiet, and
five polls of the same bad news produce one alert, not five. Toggle in the
panel footer; stale readings never trigger either edge.

## MCP — let your agent read the gauge

`mcp/dipstick-mcp` is an MCP stdio server over the same CLI, so any MCP-capable
agent (Claude Code, Codex, Cursor…) can ask before starting a long job:

```sh
install -m 755 mcp/dipstick-mcp ~/.local/bin/dipstick-mcp

# Claude Code
claude mcp add --scope user dipstick -- ~/.local/bin/dipstick-mcp

# Codex
codex mcp add dipstick -- ~/.local/bin/dipstick-mcp

# Antigravity (and other Gemini-family CLIs) — ~/.gemini/config/mcp_config.json:
#   { "mcpServers": { "dipstick": { "command": "~/.local/bin/dipstick-mcp", "args": [] } } }
```

Any other MCP-capable client registers the same way: a stdio server at
`~/.local/bin/dipstick-mcp`, no arguments, no environment.

Three tools, all read-only: `quota_status` (everything, with pace and reserve
state), `can_i_start(minutes, model?)` (GO / WAIT-with-recovery-time / NO_DATA —
never a downgrade suggestion; `model` narrows judgement to that model's scoped
windows plus the shared ones it drains), and `which_subscription` (what an anonymous launch would
ride — the name only, no command line). The tool descriptions carry the reading
discipline, so an agent quoting them inherits the pace/imminent/stale rules
instead of re-deriving them wrong. Launching stays with whatever tooling you
already trust; the server has no tool that acts.

## Model and effort

dipstick has no opinion about which model a job deserves, or how deep its
reasoning should run. That belongs to whatever decides *what the job is* — a
rubric, a skill, your own judgement — and it is settled before the gauge is
consulted. The gauge answers one question about that decision: can it run right
now?

Keeping the two apart matters, because when a pool is short they start to look
like the same question and are not. "This job needs the deep model" is a
statement about the task. "That pool has 4% left" is a statement about the
calendar. Let the second rewrite the first and a job that needed the big model
quietly ships on the small one, with nothing in the log saying so. That is why
`can_i_start` answers GO, or WAIT with the recovery time, and never "use the
smaller model instead".

Where the gauge does know about models is capacity. A plan can carry a per-model
cap alongside its shared window — a Claude Max meters Fable separately, agy pools
by model family — so the model you picked can be blocked while the account as a
whole is fine, or the reverse. `can_i_start(minutes, model: "...")` narrows the
verdict to that model's own windows plus the shared ones it also drains, and the
panel gives each cap its own row.

The order that keeps them straight:

1. Pick the model and effort from the task — scope, blast radius, novelty.
2. Ask the gauge whether that pick can run now.
3. GO, launch. WAIT, wait or take another task. Never downgrade to fit.

Effort never reaches dipstick at all. It changes how much a run spends, so it
surfaces afterwards as a bigger number in the token history — the setting itself
is not something the gauge can see.

## Credits

Credits are what lets work continue past a plan's limit — Codex's prepaid
credit balance, Claude's pay-as-you-go *extra usage*. Each card shows what is
left, what was spent today and what was spent this week (from Monday):

```
Credits        left 61,288   today 0   this week 0
```

Neither vendor reports spending per day, so it is derived: the balance (Codex)
or the month-to-date total (Claude) is recorded on every refresh, and only
consumption between readings is counted — a top-up or a month rollover is not
spending. Until a full period has been recorded the line says since when.

Credits are shown, never weighed. Spending past a plan limit is a money
decision, so they stay out of the pace pick and out of `can_i_start`; the MCP
`quota_status` carries them for display. Nothing is ever consumed — the Codex
server exposes a reset-credit consumer beside the reading, and dipstick does
not call it.

## Resets

A Codex card also lists the usage-limit resets the account holds: how many, what
kind, and when each runs out, in orange for the last three days. They come with the
usage reading. dipstick only shows them; using one is up to you, in Codex under
`/usage`. Claude's reading carries no such list, so its card has none.

**Last reset** shows when the weekly limit last refilled and how often it has.
Click it for the list: when, how full it was, and whether it came on schedule or
early, and by how many days. An early one is marked "reset used" when a held reset
was spent at that moment and "automatic" when none was. The panel lists the latest eight, the dashboard all of
them. dipstick finds these in its own readings, so the list
starts with what it already recorded and is kept for 180 days. Vendors do not say
why a limit refilled early, for everyone or for one account, so dipstick does not
guess. A plain "early" is one with no count of held resets to compare: found from
before dipstick kept one, or from a vendor that gives none.

## Tokens

The dashboard also shows what this machine actually spent, read from the same
local logs: tokens per hour in the current window, split into output, fresh
input and cache reads, with the cache hit rate.

Spend is broken out by model, because models do not drain a window at the same rate and a plan can carry a per-model cap of its own alongside the shared one.

That is also how the remaining figure is expressed, where it can be trusted at all: how much is left depends on what you run next, so the panel answers per model — what each one alone would spend to finish the window — and mixing lands somewhere between. The weights come from a non-negative fit of hourly drain against each model's spend, kept only when it explains the window (R² ≥ 0.7). Failing that, a single blended range needs R² ≥ 0.4. Failing both, the panel says so.

It stops short of a "tokens remaining" figure in most places, on purpose.
Neither vendor publishes how a window's capacity is spent, so the only honest
conversion is one fitted from finished windows — and dipstick measures how much
those windows disagree before quoting anything. Where they agree well enough the
figure appears as a range with that spread attached; where they don't, the panel
says so and points back at the percentage, which is exact. Measured here, 7-day
windows land near ±60% and five-hour windows near ±200%, so the short window
shows spend and no estimate.

The reason is visible in the numbers: cache reads are ~97% of the token count
and almost none of the limit, and their share moves from window to window.

## How it decides what's a problem

**Time-to-recovery, not the raw percentage.** 30% left on a 5-hour window and 30%
on a 7-day window are different problems: the first clears over lunch, the second
holds for days. Windows resetting within the hour are labelled *recovering* and
stop driving the verdict; whichever window actually constrains new work is
labelled *binds*.

Levels are `GO` (60%+), `TIGHT` (30–60%), `LOW` (under 30%) and `BLOCKED`. These
are starting points, not physics — a run's cost varies enormously by codebase and
task. dipstick records every reading, so once you have a day or two of history the
burn rate it shows is a better guide than the defaults.

## Config

Everything below is optional — `~/.config/dipstick/config.json`:

```json
{
  "reserve": { "Claude": 30 },
  "policy": {
    "Claude Max": ["2nd", "deadlines only"]
  },
  "imminent_minutes": 60
}
```

**`reserve`** keeps a percentage of a subscription for your own use. If you chat
with Claude on the same plan your agents run on, a floor stops background jobs
from eating the conversation you're having. Below the floor a subscription is held
back — unless you name it as main, which is an explicit override that burns
through it and says so on the page.

**`policy`** is your own note per subscription (a rank, a rule, whatever order you
work by). dipstick only displays it; it does not act on it.

## Pace, and how the launch target is chosen

Every reading also shows its **pace surplus**: how far it sits from where a
perfectly even spend would have it (`94% (+4)` — the window just reset, so 94%
is level pace, not headroom; 40% the day before a reset is plenty). A window with
90% or more left is never marked tight. When recent spending would empty a window
before it resets, the panel says when: *At this rate, empty tomorrow around 15:00*.
The weekly window is judged on the last day, the 5-hour one on the last two hours. Verdicts are
graded against this surplus, not against fixed percentages.

`--main-cmd` picks the subscription a new launch should burn, in one of two modes
(`--main-mode`, or the toggle in the web header):

- **weighted** (default) — best pace among subscriptions that are free to burn,
  with the main getting 10%p of stickiness so a marginal difference never flips
  the account mid-day. Pools with a `reserve` floor are *kept for their own use*
  and never enter the pick unless you named one as main — that is the opt-in.
- **pinned** — absolute for dispatch. The main takes every anonymous pick,
  overriding the pace calculation and the reserve floor: concentrating spend is
  the whole point of the mode. A typed `--vendor` is the one thing it does not
  cross — the human already chose the tool, and answering with another vendor's
  CLI would replace the command, not concentrate spend.

Either way it only answers "which one, right now". It still launches nothing.

```sh
dipstick --bar-window binds|5h|7d|both   # what the menu bar shows (binds = Auto)
```

Each subscription shows its logo, its plan (MAX, PRO, PROLITE) and what is left,
labelled `5h` or `1w`. Antigravity meters its Gemini and its Claude·GPT models apart,
so each family gets its own figure. By default (**Auto**) that is the window that runs
out first. `5h` or `7d` keeps the columns on one horizon so they compare directly; a
subscription without a window of that length (Codex meters 7 days only) shows the one
it has. `both` shows every window.

Whichever you pick, once a window runs short the bar shows all windows of that quota,
fills the short one orange or red, and adds the credits left (`+8.7k`), if any.

The order is Claude, Codex, Antigravity, with the main subscription always first. Drag
the cards in the panel for an order of your own; the menu bar has its own order, in Settings.

### Dashboard

**Dashboard** opens the full page in a window of its own: every limit with its pace and reset
time, and the tokens this machine spent. It follows each reading while it is open.

### Updates

Once a day the app asks GitHub whether there is a newer release and says so in the panel;
**Install** puts it in place and reopens. *Install them automatically* in Settings does it
unasked, when no window of the app is open. The CLI (and the MCP server, if installed as a
file rather than a link) is updated together with the app. The download must match the
SHA-256 GitHub publishes for it; the app is ad-hoc signed, so there is no developer
signature behind that. The daily check can be turned off.

### Settings

**Settings** at the foot of the panel holds the language (same as this Mac, Korean or
English), start at login, alerts, and what the menu bar shows: which limit, and which
quotas and gauges. Click one to show or hide it, drag it to move it. `dipstick --lang
auto|ko|en` and `--bar-window` do the same from a terminal.

**Codex is one account per person.** dipstick shows that one account and
launches only on it; pace never moves work elsewhere, so an account that runs
out stops. If the machine still holds other Codex logins they drop out of view.
A Codex main is the account; otherwise set it once with
`dipstick --set-codex KEY`. With several logins and none chosen, all are listed
so one can be picked, and `--vendor codex` refuses to answer.

`--vendor` pins the **tool**. For Codex the answer is that one account; for
others the account still follows the pick. If the main is pinned to a different
vendor, the pick stays inside the vendor you asked for — what you typed wins.
That makes bare `codex` / `claude` routable through a shell function:

```sh
_dipstick_run() {
  local want="$1"; shift
  local pre
  if pre="$(command dipstick --main-cmd --vendor "$want" 2>/dev/null)" \
     && [[ "$pre" == *"$want"* ]]; then
    eval "$pre" '"$@"'
  else
    command "$want" "$@"    # wrong vendor, or no dipstick — never break the command
  fi
}
codex()  { _dipstick_run codex  "$@" }
claude() { _dipstick_run claude "$@" }
```

The `$pre == *$want*` check is defence in depth: the CLI already keeps a typed
vendor, so the guard only matters if an older dipstick answers — the prefix is
used only when it names the vendor you asked for, and the plain binary runs
otherwise.

A typed vendor also bypasses the reserve-floor exclusion: the floor exists to
protect your own use of that tool from background jobs, and you typing the
command *is* that protected use. The anonymous pick (no `--vendor`) still keeps
reserved pools out unless one is the main.

## What it doesn't do

It doesn't launch anything, queue anything, or switch subscriptions for you. It
reports and it remembers which one you picked. Deciding is yours, and anything
that dispatches work should stay whatever you already use.

## License

MIT — see [LICENSE](LICENSE).

## OpenCode and unavailable plans

OpenCode has a display-only card: OpenRouter spending today and this week comes
from `GET https://openrouter.ai/api/v1/key`, using the OpenRouter key already in
`~/.local/share/opencode/auth.json`. Only that service receives the key. Responses
are cached for five minutes per key. These are UTC periods, not local periods.
`limit_remaining` is the key spending allowance, not the account credit balance;
when no key limit is configured the card says so instead of claiming zero or
unlimited credits. Account balance requires a separate management key, which
dipstick does not request. Failed polls keep the last reading with its age.

Zen free-model tokens today and this week come from a read-only connection to
`~/.local/share/opencode/opencode.db`, in the computer's local timezone. Only
assistant messages from provider `opencode` with a `-free` model or `big-pickle` are counted;
input, output and cache tokens are summed, without double-counting reasoning
already included in output. Missing or unreadable history is stated explicitly.
OpenCode usage never enters launch selection or capacity verdicts.

ZCode shows no card when signed in without a plan, since there is nothing to
measure; a signed-out ZCode still says so on its card.

Claude collection needs a live login. If both access and refresh tokens have
expired, run `claude auth login`; the next poll replaces the STALE reading.
