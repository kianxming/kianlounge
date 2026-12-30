# OMH for iPhone: implementation brief

## Goal

One iPhone app that is the phone version of OMH Desktop. It connects to the
Hermes server on the owner's home desktop, where oh-my-hermes (OMH) is
installed as a plugin. The app is a fork of Hermex (MIT). Hermex already covers
chat, inline images, model choice, sessions, approvals, files, Kanban, usage
and bots. What it lacks, and what this brief adds, is OMH: the task board
(DAG runs), the plan, and the state of both inside a chat.

Quality bar: calm, fast, native, one-handed. A person glances at the phone and
knows whether the work at home is running, waiting on them, failed or done.

## Ground rules

- Read `AGENTS.md` in this folder first. Its rules hold: no Swift comments, no
  sleeps or polling loops in tests, no new dependencies, tolerant decoding,
  `@MainActor @Observable` view models, Dynamic Type, VoiceOver, Reduce Motion.
- Never invent an endpoint, field or command. Everything needed is below.
- Put OMH code in new files (`Features/OMH/`, `Models/OMH*.swift`,
  `Networking/Hermes/HermesOMH*.swift`) and keep edits to existing Hermex files
  small, so upstream changes stay easy to merge.
- `project.pbxproj` lists files one by one. Every new Swift file needs a build
  file, a file reference, a group child and a Sources entry. Compare how
  `HermesInsightsClient.swift` and `HermesInsightsClientTests.swift` appear.
- UI strings for OMH live in a new catalog, `Resources/OMH.xcstrings` (table
  `OMH`), with English source and Korean translation. Do not add OMH keys to
  `Localizable.xcstrings`, which needs 19 languages per key. Add
  `extension String { init(omh key: String.LocalizationValue) }` that reads the
  `OMH` table, and use it for every OMH string. Teach
  `ci/check_string_catalog.py` that keys extracted from OMH source files belong
  to `OMH.xcstrings`, check both directions, and require Korean for every key.
- There is no Swift UI toolchain on the Linux development machine. The build
  and tests run on a macOS runner after a push, so write code that compiles the
  first time: check every type, initializer and access level you call against
  its real declaration.

## Server contract

Base path `api/plugins/omh`, GET only, same authentication as every other
Hermes REST call. Real responses are in `HermesMobileTests/Fixtures/OMH/`.

| Call | Query | Success body |
|---|---|---|
| `runs` | `limit`, `session`, `profile` | `{runs: [Run], truncated, schema_version}` |
| `run` | `key`, `run`, `profile` | `{run: Run + criteria, verdict, verdict_reasons; nodes: [Node]}` |
| `hud` | `session`, `profile` | `{todo, dag_runs, version, ...}` |

- A failure is HTTP 200 with a non-empty string in `error`. A null or missing
  `error` is success.
- 404 from `runs` means this server has no OMH board. Then read `hud` once: if
  that answers 200, OMH is installed but too old (say to run `omh update` on
  the computer); if it is 404 too, OMH is not installed or not enabled (say to
  run `omh setup` on the computer for the default profile). For a named profile,
  show `omh apply --profile '<name>'` with shell quoting. This requires installed
  OMH skills and respects an explicit opt-out. Other failures allow a retry.
- Read the status with `HermesConnection.answer` before `accepted`, because
  `accepted` turns a 404 that has a `detail` into a refusal without a status.
- Times are epoch seconds as numbers, or null.
- Unknown states, roles and fields must never fail decoding. Skip a single
  malformed row without losing the list. Reject detail with a different key or
  run, or without a nodes array. An empty array is valid.

**Run**: `key`, `run`, `title`, `goal`, `state`, `counts {total, done, running,
out, failed, parked, waiting}`, `started`, `updated`, `ended`, `session`, and
sometimes `verdict`. Identity is `key` plus `run`.
States: `running`, `done`, `paused`, `needs_repair`, `stopped`, `cancelled`,
`unavailable`. Verdicts: `verified`, `unverified`, `inconclusive`,
`verify_failed`. In a list, a missing verdict means nothing was judged yet.

**Detail** adds `criteria [{id, text, verdict?: met|unmet|unobserved,
evidence?}]` and `verdict_reasons`, strings such as `criteria_unmet:a,b`.
Explain known reasons in words and hide unknown codes.

**Node**: `id`, `label`, `deps`, `layer` (int or null), `state`, `role`
(`build`, `verify`, `review`, ...), `origin`, `category`, `model`, `provider`,
`route`, `route_why`, `child_session`, `attempts [{n, state, started, ended,
summary, workspace?, parked?}]`, `handoff {present, text (Markdown),
truncated}`, `links [{url, kind: pull_request|merge_request}]`, and `parked
{handle, wake_at, wake_asked, parks_left}` when parked.
States: `ready`, `waiting`, `held`, `handed_out`, `running`, `returned`,
`accepted`, `carried`, `repaired`, `failed`, `blocked`, `parked`, `stopped`,
`cancelled`, `superseded`, `interrupted`. Attempts can also report `retry` or `escalated`.

**Plan** (`hud.todo`): `status` (`absent`, `established`, `all_done`, `stale`),
`title`, `own_record`, `plan_stage`, `deferred_reason`, `counts {total, done, skipped, active, pending}`, `items [{text,
state: pending|active|done, phase?, depth?, blocked_reason?}]`. Show it only
when it has items, `own_record` is true and the status is not `absent`.

**Words matter.** *Completed* describes a worker, *Accepted* describes its
result, *Verified* applies only to the goal and only when the server's verdict
is `verified`. A finished run with `verify_failed` says "Verification failed".
Any other finished run without `verified` says "Done, not verified".
When only the category is known, show “Type: quick” (유형: quick) as one
unit at every text size. Keep the server’s category name in every language.
Other metadata uses middle dots, with line breaks at accessibility sizes.

## Screens

### 1. OMH board (sidebar entry "OMH", first in the list, on by default)

- Show **Needs attention** (`needs_repair` and `paused`), **In progress**
  (`running` only), then **Recent**. Omit empty sections. Show each run once
  as a normal row, newest first by `updated` within its section.
- A row: title; one line of goal if it differs from the title; a segmented
  progress bar (done, out, failed, rest); a fraction such as "2/5"; relative time; and a
  state chip with a symbol and a word. Colour never carries meaning alone.
  At accessibility sizes show "2 of 5 steps" instead of the fraction. Always
  speak the full phrase. Highlight failures. Keep the bar 3 pt high and leave
  a 1 pt canvas-coloured gap between different colours, including the remaining
  portion. At accessibility sizes leave 8 pt above and below the bar.
- Pull to refresh. While the screen is visible and the app is active, refresh
  every 5 seconds if any run is `running`, `paused` or `needs_repair`,
  otherwise every 30 seconds. Stop when it is not
  visible, in the background, or the plugin is missing. Never overlap requests.
  A failed refresh keeps the last list and says so quietly.
- States: loading, empty (one sentence on how a run starts, plus **New OMH
  task**), not installed, too old, error with retry, truncated list note.
- **New OMH task** opens a new chat through the existing
  `AppIntentRouter.openNewChat(prefilling:server:profile:)` with
  `/dag-ulw ` as an unsent draft. Offer it only if the server's skill list has
  an enabled skill named `dag-ulw`.

### 2. Run detail (push)

- The header shows the title, goal, state, progress, elapsed or total time,
  and verdict in words. Show positive failure and waiting counts after progress.
  Explain known verification reasons with counts of steps, reports or
  requirements. Omit internal IDs and unknown reason codes. An open check
  says “Verification isn’t finished yet.”
- **What counts as done**: criteria with met, unmet or not checked, and
  evidence when present.
- **Steps**: grouped by `layer`, drawn as a vertical flow that reads top to
  bottom on a phone. Steps in one layer run side by side in time, so show them
  as one group. Leave 20 pt after a parallel group when no connector leads
  to the next layer. Each step shows its state symbol, label, role when it
  is `verify` or `review`, model, duration, and "after A, B" for dependencies.
  Show the labelled category on a step card only when it has neither a model
  nor a displayed role. Keep the model alongside a displayed role when available.
  Superseded steps are collapsed. If any visible step is `failed`, show
  “Tap the failed step to see what went wrong.” once as a muted footnote
  directly under the Steps caption, 8 pt above the first row.
- **Open chat** goes to the parent session through the existing deep link
  route, `HermesDeepLink.sessionURL(for: HermesSessionDestination(...))`.
- Same refresh rules as the board. If the run disappears, say so.

### 3. Step detail (push)

State in words, model and route, each attempt with times and summary, why it is
parked and when it wakes, the handoff rendered with the existing
`MarkdownRenderer`, pull request links, and **Open worker chat** when
`child_session` is present. Text is selectable. Use the same labelled category
when neither a model nor a route is known. Show each nonempty workspace note.
Translate only exact “Workspace unobserved” sentences with known reasons,
explaining why changes could not be checked or that the check is pending.
Keep all other server sentences intact, including paths and unfamiliar codes.

### 4. Inside a chat

- When the chat's session has a run in progress or an own plan with open items,
  show one compact strip above the composer, in the same stack and style as
  `HermesPlanStrip`: title, state word and progress. When a run needs attention,
  show the attention word after progress in place of the state word.
  Prefer the newest run needing attention, then the newest running one.
  The sheet lets the person switch between active runs and shows the own plan
  even when finished. The switcher shows the run title and a small chevron
  on one line, at most 150 pt wide and at least 44 pt high. Add the slug only
  for duplicate titles in both the switcher and its menu. VoiceOver reads "Run"
  and the full name. For matching plan items, show only OMH when it adds run,
  phase, reason, state or status information. Otherwise keep the Hermes strip.
  Use counts to decide whether work remains and flag shortened lists. A done
  item with a blocked reason was skipped. Subtract skipped items from done
  for progress. Show stale, deferred (with reason) and approval states.
- Read `runs?session=` and `hud?session=` when the chat opens, when a turn
  starts or ends, and every 8 seconds only while a turn is active and the app
  is in front. Defer background reads into one on return. Keep only the failed
  part of a refresh unchanged. A 404 stops reads for the answering profile on
  this connection. Refresh once when detail finishes or disappears, or on
  dismissal if the sheet hasn’t already triggered that refresh.
- From this sheet a person can prepare a follow-up in the composer, never send
  it. Offer **Continue this run** for `needs_repair` or `running`, and
  **Retry this step** for a `failed` step unless paused or cancelled.
  To resume a paused run, press `r` on the run row in the OMH TUI.
  - `/dag-ulw Continue run <run>. First check omh_dag action=status run=<run>. Keep its goal, scopes and restrictions, and do not redefine the run.`
  - `/dag-ulw Retry <node> in <run>. First check omh_dag action=status run=<run>. If that node is still an open failure, use omh_dag action=repair with one new repair node and a changed strategy inside the original scope. Do not redefine the run or retry unrelated steps.`
  Put the prepared command first, including for **New OMH task**. Keep the
  previous draft after a blank line. Replace only a previously prepared OMH
  command and keep the rest of the draft exactly once. In Hermes, keep a
  first-line `/dag-ulw` invocation ahead of quotes even after edits or before
  the skill catalog loads. Other quoted commands keep the usual quote order.
- Allow one skill expansion at a time. If the staged files change during
  expansion, keep the draft and files for retry. Queue skills during a turn.

## Look

Dark first. Use the default `omh` theme, AppFont and app colour tokens. No raw
colours in views. Values below are dark / light.

- Canvas 0B090D / FFFFFF, surface 1B181E / F7F5F8, raised 232026 / F2EFF3.
  Grouped canvas matches canvas, surface 121014 / F7F5F8, raised 1B181E / FFFFFF.
- Text F3EFF4 / 19151B, muted 9A929D / 605864, link B9B0FF / 5B4FD1.
  Code 121014 / F7F5F8, inline code 232026 / E9E5EB. Text contrast at least 4.5:1.
- Line 29252C / E3DEE5, strong 3D3640 / CBC4CF. Own bubble 3C2A3B / F3DCEA,
  answer 1D1A20 / F2F0F4.
- Running F07CC4 / C4367F, waiting E9A23B / 94570A, failed F08A8A / C0392B,
  done 7FD6A4 / 17743F. Other states neutral. Pair colour with a word and symbol.

System type, medium or semibold titles. Small muted metadata and medium
section captions with 0.7 pt tracking. Tabular times and counts. Monospace
only for code, paths and commands.

Use a footnote-sized info symbol at the leading edge of each note, aligned
with the first line. Leave 6 pt before the text and align wrapped lines with
that text. Leave 4 pt between notes and 12 pt before an action button,
including in lists with zero vertical row insets.

Steps are boxes with a thin outline and one 2 pt state line. Radius 6 for
boxes and buttons, 4 for code chips, 10 for bubbles. Solid accessories up to
radius 10. Composer radius 14 with a 1 pt strong line. No resting shadows.
Only the enabled send button gets the 120-degree accent gradient (A646C4,
D33C8D at 55%, E0595E), a white arrow and radius 10. Custom accents stay
solid. Never put the gradient behind text. Selection stays grey.
Animate state changes only, 140-180 ms. No animation with Reduce Motion.

## Fork changes

- Display name `OMH`. Bundle id `com.kianlounge.omh`, app group
  `group.com.kianlounge.omh`, empty `DEVELOPMENT_TEAM`; keep the
  `Local.xcconfig` override for the owner's own Apple team.
- Replace the product word "Hermex" with "OMH" in text a person sees (Swift
  literals, both string catalogs, Info.plists, and tests that assert that
  text), by a rerunnable script `ci/rebrand.py`. Leave type names, file names,
  the plugin name `hermex-push`, URLs, licence and attribution text alone.
- Nothing may reach the original author's services: remove sending of usage
  reports and their consent card and settings page; remove the tip, supporter,
  rating and star entries and cards; and the hosted push relay default. Point
  problem reports at nobody: keep only "copy support details".
- Offer local reply alerts only in webui chats. Show the switch and its
  search result when a webui server is saved or the switch is already on.
- About page: say that OMH is an unofficial fork of Hermex by Uzair Ansar under
  the MIT licence, and that it is not made by the oh-my-hermes project. Keep
  `LICENSE` and all third-party notices.
- App icon: the OMH mark (`docs/omh/icon.svg`) for every icon variant.

## Tests

Cover, with the real fixtures: decoding of all fixtures; an unknown state, a
malformed row and a null layer; query strings including `profile` and
`session`; the 404 cases; the `error` body; ordering and sections; refresh
cadence through an injected clock; stopping after a 404; the follow-up texts;
and that Korean strings resolve. Add `OMHScreenshotTests`, which renders the
board (busy, empty, not installed), the run, a failed run, the step and the
chat strip in dark, light and the largest accessibility text size, at iPhone 17
size, in Korean, and writes PNGs to the folder named by the `OMH_SCREENSHOTS`
environment variable, skipping when it is unset.
