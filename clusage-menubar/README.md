# Clusage — Claude usage in your macOS menu bar

<img src="assets/menubar-screenshot.png" alt="Clusage in the menu bar: 5H session gauge with reset time on the left, WK and F (Fable) weekly gauges on the right" width="654">

A Stats-style macOS menu bar app showing your Claude Code usage as a compact
two-column grid of mini progress bars. With Claude Code installed and signed in it
needs no setup; otherwise paste your claude.ai session cookie once. No API key.

**Left column:** 5-hour session gauge · `RESETS` time for that window (12 or 24h, follows your system setting)  
**Right column:** `WK` weekly usage across all models · `F` Fable weekly usage  
**Codex column (only when Codex is installed):** `1D` / `7D` estimated Codex cost · `MO` monthly limit gauge · `RST` monthly reset date — see [Codex column](#codex-column)  
**Colors:** green <70% · yellow 70–89% · red ≥90%  
**Auto-refresh:** every 5 minutes by default (plus an immediate fetch on wake) — pick
1/2/3/5/8/13 minutes via **Settings → Refresh Every** in the dropdown; the choice persists in the
`com.mlg87.clusage-menubar` preferences domain under key `refresh_interval_minutes`.  
**Usage-based billing:** orgs with a monthly spend budget instead of 5-hour/weekly limits are supported — see [Monthly budgets](#monthly-budgets-usage-based-billing)  
**Providers:** show either Claude or Codex or both via **Settings → Show in Menu Bar** (keys
`show_claude` / `codex_column_visible`) — see [Showing one provider or both](#showing-one-provider-or-both).

---

## Menu bar layouts

**Settings → Menu Bar Layout** in the dropdown switches between three layouts (persisted under
`menubar_style`):

- **Usage Grid** (default) — the layout above: percent *used* per limit, the 5h
  reset time in its own `RESETS` cell, Codex costs in the third column. Each
  provider's block starts with its logo (✻ Claude, the OpenAI blossom for Codex).
- **Remaining Capacity** — answers "how much room is left, and when do I get
  more?" at a glance:

  ```
  ✻  5h  ▰▱▱▱▱ 24% left · ↻19m   │  ✿  Mo  ▰▱▱▱▱ 21% left · ↻19d
     Wk  ▰▰▰▱▱ 56% left · ↻3d    │
  ```

  One block per provider, marked by an icon (✻ Claude, the OpenAI blossom for
  Codex). Every displayed limit is a segmented bar that *drains* as you use
  capacity, followed by `% left` and a `↻` countdown to its reset — exact
  dates/times stay in the dropdown. The model-specific weekly limit replaces the
  all-models week only when it is the tighter one (labelled `Wk(F)`). Codex shows
  the real monthly limit when ChatGPT reports one, otherwise your personal budget,
  labelled `Budget` so it can't be mistaken for a provider limit (past the budget
  it reads `$18 over`). On Plus/Pro, Codex shows its own `5h` and `Wk` rows instead.
  Dollar estimates and secondary limits live in the dropdown.
  Colour signals attention rather than consumption: neutral bars, **amber** when
  ≤30% remains, **red** when ≤10% remains.
- **Center Dash** — a wider, glanceable two-row display inspired by a dashboard
  layout. Each provider gets one long track: the solid fill is weekly usage and
  the dashed overlay is five-hour usage; where the dashes cross the fill they are
  cut out of it, so both stay readable. Compact `Wk 12% · 5h 46%` values sit beside the
  tracks with the next five-hour reset countdown at the end. On Codex plans that
  do not expose primary/secondary rate-limit windows, the GPT row falls back to
  a solid monthly-usage bar and `MO97 · 7D$…` instead of empty Wk/5h values. Reset
  countdowns are per row: GPT uses its monthly reset while Claude uses its
  five-hour reset.

  <img src="assets/menubar-center-dash.png" alt="Center Dash in dark and light menu bars: a GPT row with a solid monthly bar, and a CLD row with a solid weekly fill and a dashed five-hour overlay, shown at W54 · H38 and at W18 · H64" width="299">

---

## Dropdown

One drawn card per visible provider, laid out the way dedicated usage trackers
([CodexBar](https://github.com/steipete/CodexBar) and others) have converged on:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/dropdown-dark.png">
  <img src="assets/dropdown.png" alt="Clusage dropdown: a Claude card with Session, Weekly and Fable-only meters, each with a pace marker, reset time and pace verdict; a Codex card with a monthly credits meter, cost tiles, a 30-day daily cost chart and top models; then Refresh Now, Open Claude Usage, Open Codex Usage, and Settings with its submenu open" width="604">
</picture>

<sub>Rendered from the app's own menu code with sample numbers.</sub>

- **Header** — provider, plan badge when one is reported (`Business`), and
  `Updated 2m ago`.
- **One meter per limit** — `% used`, a bar with a tick where an even burn would
  be by now, `Resets in 4h 6m · 1:30 PM`, and a pace verdict: `On pace` (within 2
  points), `14% in reserve`, or `Runs out in 2h 10m` when the current average
  rate empties the limit before it resets. Pace stays hidden until 3% of the
  window has passed. Bars are blue until a limit needs attention: amber at
  70–89%, red at 90%+, always with an icon and words rather than colour alone.
- **Cost extras** from local logs, on the Codex card and on the Claude card —
  cost tiles (today / 7 days / 30 days / this month), a 30-day daily cost chart
  (today highlighted, hover a day for detail), and the top models over 7 days.
  Costs are API-equivalent estimates. See [Claude cost extras](#claude-cost-extras).
  The tiles sit under a "Costs" sub-title, below the "Stats" header, which has a chevron (▾ / ▸): click it to hide or show
  all three, and the notes under them, without closing the menu. The choice is
  remembered per provider across restarts. The meters and the Issues section
  never collapse.
- **Menu bar key** — with Center Dash active, a one-line legend for the solid
  (weekly) and dashed (5-hour) marks.
- **Open Claude Usage / Open Codex Usage** open each provider's own usage page.
- **Settings** holds every preference (refresh interval, layout, providers, Codex
  column, session cookie, Launch at Login) one level down, so the top level is
  usage and actions.

### Problems and warnings

Every data source (the Claude usage fetch, the Codex limit fetch, the Codex and
Claude log scans and the price download) reports its failures to one place. While any
problem is active:

- **Menu bar badge** — a small mark at the right edge of the item in all three
  layouts: a yellow triangle for a warning, a red circle for an error (the worst
  active problem decides which). No problems, no badge.
- **Issues section** — at the top of the dropdown, one line per problem with what
  to do about it and how long it has been going on. It cannot be collapsed or hidden.
- **Warning** means degraded but still showing last-good data or estimates (a
  failed Codex limit fetch falls back to your personal budget when prices are
  available; prices more than 3
  days old). **Error** means nothing usable to show (Claude Code signed out or not
  installed, claude.ai rejected the cookie, Codex sign-in expired, no prices at all).
- **Two failures in a row** — network errors, timeouts and server (5xx) errors
  raise a problem only on the second consecutive failed refresh, so one dropped
  request after sleep does not light the badge. After the first such failure the
  last limit reading stays on screen. Failures you have to act on
  (rejected cookie, missing token, an unrecognised response) show at once. A
  successful refresh clears the problem.
- **Prices** — cached prices are used silently for up to 3 days if the download
  keeps failing; after that a warning appears. With no cache and a failed
  download, "Pricing unavailable" is an error and cost figures show token counts only.

A plan without a monthly spend control (Codex) is not a problem and raises nothing.

---

## Codex column

If the OpenAI Codex CLI (or Codex Desktop) is installed — i.e. `~/.codex/sessions`
or `~/.codex/archived_sessions` exists — Clusage adds a third column showing Codex
usage next to the Claude gauges:

```
5H  ▓▓░░ 42%  │  WK ▓░░░ 17%  │  1D $15.7    7D $29.7
RESETS 9:00 PM │  F  ▓▓▓░ 90%  │  MO ▓▓▓░ 84%  RST 8/31
```

- **`1D` / `7D`** — estimated Codex cost today and over the rolling last 7 days,
  parsed locally from `~/.codex/sessions/**/*.jsonl` (no network, no auth).
  Switch to raw token counts via **Settings → Codex Column → Token Counts**.
- **`MO`** — the month gauge. When your ChatGPT workspace has **spend controls**
  enabled, this is the real monthly limit (credits, or dollars when the workspace sets it
  in dollars) fetched from
  `chatgpt.com/backend-api/wham/usage` (standard green/yellow/red limit bands) and
  `RST` shows the reset date. Auth is zero-setup: the Bearer token is read fresh
  from the Codex CLI's own `~/.codex/auth.json`, never logged, never sent anywhere
  but `chatgpt.com`; a stale token self-heals the next time you run `codex`.
- **Plus/Pro** — ChatGPT reports 5-hour and weekly limits from the same endpoint, so
  the column shows them the way the Claude block does: `5H` gauge above `RESETS 2:39 AM`,
  then `WK` gauge above the `7D` estimate. The local session logs also record these limits
  but only as of this Mac's last Codex turn; they are used only when the fetch fails.
- **`MO` fallback** — plans without spend controls report no limit at all, so the
  gauge instead frames month-to-date estimated cost against **Settings → Codex Column →
  Monthly Budget** (default $100/month): green at or under budget · yellow up to
  2× · red beyond 2×.

The dropdown gains a **Codex** card (see [Dropdown](#dropdown)) with the limit
meter, cost tiles, a 30-day daily cost chart, the top models over 7 days, sessions
active today, and any limit/spend-control flags OpenAI reports.

### Showing one provider or both

**Settings → Show in Menu Bar** lists both providers with a checkmark each — uncheck either
to drop it from the menu bar and the dropdown. One must stay visible: the last
checked provider is drawn greyed out, so the rule is apparent instead of a click
that does nothing. With no Codex install detected both entries are greyed out,
since hiding Claude would leave a bar of dashes and the Codex entry promises a
column that can't appear. A hidden provider costs nothing — no Claude usage check
and no session-log scan — and is refreshed the moment you turn it back on.

### How Codex costs are estimated

Codex business/credit plans never expose 5h/weekly percent windows or a credit
balance to the client (`rate_limits.primary/secondary` and `credits.balance` are
null in every session log), so cost-from-tokens is the honest usage signal.
Each turn's `last_token_usage` (the per-turn delta) is priced at the **standard
API tier** using live prices from [LiteLLM](https://github.com/BerriAI/litellm)'s
`model_prices_and_context_window.json`: uncached input at the input rate, cached
input at the cache-read rate, output at the output rate, and a request whose
prompt is over a model's long-context threshold (for example 272K tokens) at that
tier's rates. Model attribution comes from each session's `turn_context` lines
(falling back to `session_meta.base_instructions.provenance.model` for ambient
Codex Desktop sessions). Treat the numbers as API-equivalent estimates, not a
bill — credit-plan internal rates may differ.

Prices are fetched at launch, filtered to OpenAI and Anthropic standard-tier chat
models (about 100 KB), and cached in
`~/Library/Application Support/Clusage/litellm-prices-v1.json`. The cache is used
for 24 hours before the next request (at most one successful download per 24
hours; a failed download is retried at most hourly); a `304 Not Modified` just
renews it, and a failed or unreadable download never replaces a good cache. There
is no built-in price table and no default rate: a model is matched by exact name
or exact name plus a date suffix (`-YYYY-MM-DD` or `-YYYYMMDD`), otherwise it has
no price. Only models with mode `chat` or `responses` are kept:

- A model with no price is shown with its tokens but no cost, is left out of
  dollar totals, and any total that leaves one out reads as a lower bound
  (`≥$1.05`) with a note "N models have no known price".
- Before the first download finishes the card says "Loading prices…". If the
  download fails and there is no cache it says "Pricing unavailable". Token
  counts show either way, and the menu bar falls back to tokens for the `1D` /
  `7D` cells.

The scanner covers a 32-day window and keeps a per-file `(mtime, size)` parse
cache in `~/Library/Application Support/Clusage/`, so only the first-ever scan
reads everything; every refresh after that re-reads just the files Codex is
actively appending to, and the cache is only rewritten when it actually changed.
Measured on an 814-file / 1.3 GB tree, a full parse of every in-window file takes
about 9 seconds.

Same gray-area disclaimer as the Claude endpoint: `wham/usage` is undocumented and
may change. Clusage degrades to the budget barometer when it's unavailable, and
the whole column disappears on Macs without Codex.

---

## Install

### Quick install (recommended)

```sh
curl -fsSL https://raw.githubusercontent.com/mlg87/lcj/main/clusage-menubar/install.sh | bash
```

Downloads the latest release, installs to `/Applications` (or `~/Applications`
for non-admin users), and launches it — **no Gatekeeper prompts**: releases are
signed with a Developer ID and notarized by Apple.

If Claude Code is installed and signed in, the usage bars appear within a few seconds
(see [Where Claude usage comes from](#where-claude-usage-comes-from)). Without it, a
dialog explains how to copy your session cookie from claude.ai (Settings → Usage →
DevTools → Network → `usage` request → `Cookie` request header). Paste and Save.

### Homebrew

```sh
brew trust --cask mlg87/tap/clusage-menubar   # Homebrew 7 loads third-party casks only once trusted
brew install --cask mlg87/tap/clusage-menubar
```

The cask declares `auto_updates`, so `brew upgrade` leaves updates to the app itself.

### Download the DMG (manual)

1. Download `ClusageMenubar-X.Y.Z.dmg` from [Releases](../../releases).
2. Open the DMG, drag **ClusageMenubar** to Applications.
3. Launch it; setup is as above. The DMG is notarized, so Gatekeeper opens it
   without an Open Anyway step.

### Updates

Clusage updates itself with [Sparkle](https://sparkle-project.org). On the second
launch it asks whether to check for updates automatically; change that later with
**Settings → Automatically Check for Updates**. **Check for Updates…** above
**Quit Clusage** checks now. When a scheduled check finds an update, that item
reads **Update Available (vX.Y.Z)…** until you look at it. Builds before 0.11.0
have no updater: run the quick install once more to get it.

### Build from source

Prerequisites: macOS 13+, Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/mlg87/lcj.git
cd lcj/clusage-menubar
make dmg          # builds ClusageMenubar.app + ClusageMenubar-X.Y.Z.dmg
# or just:
make app          # builds build/ClusageMenubar.app (no DMG)
```

---

## Plans without a 5-hour limit

Some Claude plans (for example the $200/mo plan, which claude.ai labels `Ultra`) have
weekly limits only. Clusage reads the plan shape from each usage response: when the
response has no 5-hour session limit, the display is built around the week; when a
5-hour limit comes back (for example after a move to the $100/mo plan), the usual
5-hour + weekly display returns at the next refresh. There is no setting.

**Dropdown** — no **Session** meter. The weekly meters are unchanged, and a
**This week by product** block shows each product's share of the week's usage
(`Claude Code 100%`), from claude.ai's own breakdown. Products at 0% are left out.
Claude Code does not report this breakdown, so it appears only when usage comes from
the session cookie.

**Menu bar** — the 5-hour cells are replaced by a weekly pace verdict: `9% reserve`,
`on pace`, `out in 2d8h` (amber), `14% over pace` (amber) or `limit hit` (red). The
verdict follows the weekly limit that is further along (all models, or the
model-specific one).

| Layout | Claude |
|---|---|
| Usage Grid | `WK` gauge above `RESETS Tue 3:04 PM`, then `F` gauge above `PACE 9% reserve` |
| Remaining Capacity | `Wk ▰▰▰▱▱ 68% left · ↻4d2h` above `Pace 9% reserve` |
| Center Dash | solid weekly fill; the dashes end where an even burn through the week would be now (dashes past the fill = reserve), then `Wk 32% · F 1%` and the weekly reset countdown. The menu bar key names the dashes `even pace`. |

When a fetch fails, the week-first display is kept (with dashes) until the next
successful response.

---

## Monthly budgets (usage-based billing)

Orgs billed by usage (for example an Enterprise org where each person has a monthly
dollar budget) have no 5-hour or weekly limits: the usage response contains no limit
bars at all, only a monthly spend figure. Clusage shows that budget in the dropdown and
in all three menu bar layouts. Orgs with 5-hour/weekly limits are unaffected.

- **Claude** is shown in dollars, from the `spend` object of the usage response (amount
  used and limit, in the budget's own currency).
- **Codex** is shown in credits, when ChatGPT reports a monthly credit limit (the same
  limit as the **Monthly credits** meter above). Workspaces whose limit is set in dollars
  (ChatGPT sends `"unit":"usd"`) show dollars instead. A unit the app does not recognize
  shows plain numbers under **Monthly limit**; the gauge, pace and reset still work.

**Dropdown** — a **Monthly spend** meter with used against the limit (`$9.42 of $1,000.00`),
the amount remaining, the time until reset, and the same pace tick and verdict as every
other meter (`83% in reserve`, `Runs out in 3d 4h`). A Codex limit in dollars gets the same
meter. A Codex limit in credits gets a **Monthly credits** meter instead, with used against
the limit beside the title (`4,279 / 4,300`) and the percent used (`100% used`).

**Menu bar** — the month the budget covers is named (`DEC`), and the reset time is not
shown because the budget resets at the end of the month; the dropdown has the exact time.

| Layout | Claude | Codex |
|---|---|---|
| Usage Grid | gauge labelled `DEC` above `USED $9 / $1000` | gauge labelled `DEC` above `USED 0 / 4300` |
| Remaining Capacity | `Dec ▰▰▰▰▰ 99% left` | `Dec ▰▰▰▰▰ 100% left` |
| Center Dash | `DEC 1% · $9` | `DEC 0% · 0 cr` |

A limit set in dollars shows dollars instead of credits: Center Dash `DEC 0% · $1` (no `cr`
suffix) and Usage Grid `USED $1 / $1000`.

With a Codex monthly limit, Usage Grid and Center Dash replace the estimated `1D`/`7D`
cost and the `RST` date with the limit gauge: those estimates come from local logs and
have no equivalent in the limit's unit. Codex without a monthly limit keeps its previous
layout, and the two providers can be in different modes at once.

**When it resets.** Claude's usage response has no reset date for the spend budget. The
reset is taken to be 00:00 UTC on the 1st of the month, as stated in the
[Spend Limits API docs](https://platform.claude.com/docs/en/manage-claude/spend-limits-api).
Codex's response includes its own reset, which is used as reported.

### Pace by working days (optional)

By default, pace measures how far through the calendar month you are. If you are away for
part of the month, that overstates how much of the budget you can spend. Turn on
**Settings → Working Days → Pace by Working Days** and the expected-usage tick and the
verdicts count only the days you work.

- The setting only appears while a monthly budget is on screen, and is **off** by default.
- The submenu shows the current month as a grid. Weekdays start as working days and
  weekend days as days off; click any day to flip it (PTO, holidays, sick days, or a
  weekend you will work). The title shows the resulting count (`December 2026 · 17 working
  days`). **Reset to weekdays** clears the month.
- It applies to Claude's monthly spend and to Codex's monthly limit, whose resets
  both fall on the 1st (UTC). A reset that is not a calendar-month boundary keeps the
  calendar pace.
- `Runs out in …` is a real time: it skips weekends and days off.
- Within a working day, expected usage is spread evenly over the 24 hours. Days are local
  dates, while the budget resets at 00:00 UTC, so the budget window starts and ends part-way
  through a local day; those partial days (including one that falls in the neighbouring
  local month) count as their share, using the weekday default.
- The on/off switch (`working_days_enabled`) is global and stays on from month to month;
  day toggles (`working_days_toggled`) are stored per month, so they never carry into the
  next month. The dropdown cards use them the next time the menu opens.
- Pace is a dropdown feature; the menu bar layouts do not change.

---

## Where Claude usage comes from

Clusage reads usage from the Claude Code CLI when it is installed, and falls back to
the session cookie when it is not, or when it fails:

- **Claude Code** — Clusage runs
  `claude -p /usage --safe-mode --no-session-persistence --output-format stream-json`.
  Claude Code answers it itself (no model request, no cost) with its own saved login;
  Clusage never reads or stores that login. Both plan limits and a usage-based monthly
  budget (the report's `extra_usage`) come through. To sign in, run `claude` and use `/login`.
  The check runs without your `CLAUDE_CODE_OAUTH_TOKEN`, `ANTHROPIC_API_KEY`,
  `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_BASE_URL` and Bedrock/Vertex/Foundry variables, which
  would point it away from that login. Variables set in `~/.claude/settings.json` are applied
  by Claude Code itself and are not removed.
- **Session cookie** — the claude.ai cookie pasted in **Settings → Set Session Cookie…**.

If neither works, the problem says what to fix: Claude Code not installed, Claude Code
not signed in, or session cookie expired. With Claude Code installed, its own problem is
the one shown. Claude Desktop alone does not count as an install.

Clusage looks for `claude` in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`,
`~/.claude/local`, the npm, Volta, Bun, mise, asdf and nvm locations, then `PATH`; set
`CLUSAGE_CLAUDE_PATH` to use another one.

The **Updated** time is when Claude Code last received the numbers: if Anthropic
rate-limits the request, it reports a saved reading up to an hour old.

### Session cookie

Resolution order:
1. **`CLUSAGE_COOKIE` environment variable** — overrides the stored value (tests/CI).
2. **UserDefaults** — stored in the `com.mlg87.clusage-menubar` preferences domain under
   key `session_cookie` after your first paste.

The cookie is stored **unencrypted** in the app's preferences plist — the same trust
level as the browser profile it was copied from. It is never logged and never sent
anywhere but `claude.ai`.

### Compliance / gray-area disclaimer

The session cookie reads `GET https://claude.ai/api/organizations/<orgId>/usage` — the
same internal API the claude.ai usage page calls. This is an **undocumented, internal
endpoint** and may change or disappear without notice. Clusage degrades gracefully
(shows "–" bars) whenever it becomes unavailable. Usage-based orgs get a `spend`
object (monthly budget) in place of the 5-hour/weekly buckets. Use is at your own discretion.

**Hosts contacted.**
`claude.ai` (usage, only when the session cookie is used; Claude Code makes its own
requests to Anthropic), `chatgpt.com` (Codex monthly limit, only when Codex is installed
and visible) and `raw.githubusercontent.com` (one `GET` of LiteLLM's public price file,
at most one successful download per 24 hours and a failed download retried at most
hourly, only while Codex or Claude cost extras are shown; it carries no cookie, token
or other user data). The Sparkle update feed is a separate, existing request.
Everything else (session logs, costs) is computed locally.

---

## Claude cost extras

When Claude Code has written logs on this Mac (a `projects` folder under the Claude
home, see below) and **Claude** is shown in the menu bar, the Claude card gains the
same cost tiles, 30-day daily chart and top-models list as the Codex card. They also
appear on usage-based orgs, beneath the real monthly spend meter. They are estimates
from this Mac's logs only (the card footnote says "Estimated from Claude Code logs on
this Mac"): usage from the Claude apps, claude.ai or other computers is not counted,
so they will not match your bill or the spend meter.

- **Where:** `$CLUSAGE_CLAUDE_HOME/projects`, else `$CLAUDE_CONFIG_DIR/projects`,
  else `~/.claude/projects`; every `.jsonl` below it, including subagent (sidechain)
  logs, which are billed and count toward their parent session.
- **What is counted:** any log line that carries `message.usage` and a timestamp, not
  only assistant messages (input, output,
  cache-read and cache-creation tokens), timestamped by the line's `timestamp` and
  attributed by `message.model`. Claude Code writes one message on several lines, so
  lines are merged by message id + request id (the copy with the most output tokens
  wins) before summing; a message repeated in two files is counted once.
- **Pricing:** the same LiteLLM price book as Codex. Cache reads bill at the
  cache-read rate; cache reads and writes both count toward a model's long-context
  threshold. Cache writes bill at the 5-minute rate (`ephemeral_5m_input_tokens`) or the
  1-hour rate (`ephemeral_1h_input_tokens`), and a log that only gives the flat
  `cache_creation_input_tokens` total is priced at the 5-minute rate. A model with
  no price is handled exactly as for Codex (no cost, lower-bound totals, a note).
- **Token counts** include cache reads and writes, so they are larger than the
  "input + output" figure on claude.ai.
- **Scanning:** a 32-day window, with a per-file `(mtime, size)` cache in
  `~/Library/Application Support/Clusage/` so only changed files are re-read.
  A failed scan raises a problem in the Issues section.

---

## Dev commands

```sh
make build    # swift build (debug)
make test     # swift run ClusageTests  (assertion-based; no XCTest needed)
make lint     # shellcheck all .sh scripts
make check    # build + test + lint
make app      # ./build.sh — release app bundle in build/
make dmg      # app + ./create_dmg.sh — DMG in clusage-menubar/
```

### Env vars

| Variable | Default | Purpose |
|---|---|---|
| `ARCHS` | `arm64 x86_64` | Architectures to build. Set to `arm64` if x86_64 CLT build fails. |
| `CODESIGN_IDENTITY` | `-` (ad-hoc) | `build.sh` / `create_dmg.sh`: signing identity. Releases use `Developer ID Application`; ad-hoc builds run locally but cannot be notarized. |
| `CLUSAGE_TARBALL` | *(unset)* | `install.sh`: path to a local `ClusageMenubar-*.tar.gz`; skips the download (script testing). |
| `SKIP_DMG_LAYOUT` | *(unset)* | Set to any value to skip the Finder AppleScript icon-layout step (used on headless CI). |
| `CLUSAGE_COOKIE` | *(unset)* | Overrides the stored session cookie at runtime (tests/CI). |
| `CLUSAGE_CLAUDE_PATH` | *(unset)* | The `claude` executable to use instead of searching; a path that does not exist behaves as "not installed". |
| `CLUSAGE_CODEX_HOME` | `~/.codex` | Codex home to scan (`sessions/`, `archived_sessions/`, `auth.json`); point at a fixture tree for tests. |
| `CLUSAGE_CLAUDE_HOME` | *(unset)* | Claude home to scan (`projects/`); overrides `CLAUDE_CONFIG_DIR`. Point at a fixture tree for tests. |
| `CLAUDE_CONFIG_DIR` | `~/.claude` | Claude Code's own config-directory override; its `projects/` folder is scanned for the Claude cost extras. Only the logs on this Mac are counted. |
| `CLUSAGE_CHATGPT_TOKEN` | *(unset)* | Overrides the Bearer token read from `~/.codex/auth.json` for the monthly-limit fetch (tests/CI). |
| `CLUSAGE_USAGE_FIXTURE` | *(unset)* | Path to a saved usage response body that is parsed instead of fetching, re-read on every refresh (draw a plan shape your account does not have). |

---

## Release procedure

Releases are fully automated by [release-please](https://github.com/googleapis/release-please)
+ [`clusage-menubar-release.yml`](../.github/workflows/clusage-menubar-release.yml).
Never create `clusage-menubar-v*` tags/releases or edit `version.txt` by hand — CI owns them.

1. Merge PRs whose commits follow [Conventional Commits](https://www.conventionalcommits.org/)
   (`fix:` → patch, `feat:` → minor, `feat!:`/`BREAKING CHANGE:` → major) touching `clusage-menubar/**`.
2. release-please maintains a release PR ("chore(main): release clusage-menubar X.Y.Z")
   that accumulates merged changes, bumping `version.txt` and `CHANGELOG.md`.
3. Merge that release PR when you want to ship. CI tags `clusage-menubar-vX.Y.Z`, builds the
   universal app signed with the Developer ID certificate, notarizes and staples it
   (`notarize.sh`), writes the Sparkle feed (`generate_appcast.sh`), uploads
   `ClusageMenubar-X.Y.Z.dmg`, `ClusageMenubar-X.Y.Z.tar.gz` (consumed by `install.sh`) and
   `appcast.xml`, publishes the release as latest, and bumps the cask in
   [mlg87/homebrew-tap](https://github.com/mlg87/homebrew-tap) (`bump_tap_cask.sh`).

Signing, notarization, the appcast and the cask bump use repository secrets (`DEVELOPER_ID_P12_*`,
`KEYCHAIN_PASSWORD`, `NOTARY_*`, `SPARKLE_ED_PRIVATE_KEY`, `TAP_DEPLOY_KEY`). The release stays a draft
until the assets upload; if the job fails, fix and re-run it. To rehearse a release,
`gh workflow run clusage-menubar-release.yml --ref <branch>` builds, signs and notarizes
that branch and uploads the files as a workflow artifact without publishing.

lcj's latest GitHub release must always be a clusage-menubar release: installed copies
read their update feed from `releases/latest/download/appcast.xml`.
---

## Troubleshooting

**Claude Code not installed** — Clusage found no `claude` executable and no cookie is
saved. Install the Claude Code CLI (set `CLUSAGE_CLAUDE_PATH` if it is in an unusual
place), or use **Settings → Set Session Cookie…** and follow the in-app instructions to
copy the `Cookie` header from DevTools on claude.ai/settings/usage.

**Session cookie expired** — claude.ai rejected the saved cookie, which is only used
without Claude Code. Log in to claude.ai again and paste a fresh cookie the same way, or
install Claude Code and sign in to stop needing one.

**Unrecognized usage data** — the usage reading had neither 5-hour/weekly limits nor a
monthly spend budget, or its format changed. Choose **Check for Updates…**.

**No Codex column** — the column only appears when `~/.codex/sessions` (or
`~/.codex/archived_sessions`) exists and **Settings → Show in Menu Bar → Codex** is checked.
Run `codex` once to create the directory. Without a Codex install both **Show in
Menu Bar** entries are greyed out, since there is nothing to switch between.

**`MO` shows dollars instead of a percent** — your ChatGPT plan reports no spend
control, so the gauge falls back to the monthly budget barometer. If your workspace
does have spend controls, make sure the Codex CLI is signed in (`~/.codex/auth.json`);
the Codex card says which case you're in: a **Monthly credits** (or **Monthly spend**, for a
dollar limit) meter for a real limit, a **Monthly budget · personal target** meter
otherwise, with a problem in the Issues section if the limit fetch failed.

**Launch at Login doesn't work** — `SMAppService` requires the app to be in a stable
location (e.g. `/Applications`). It won't work when run via `swift run` or directly
from the build directory.
