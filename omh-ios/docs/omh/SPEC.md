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
  run `omh setup` on the computer). Any other failure is an ordinary error with
  a retry.
- Read the status with `HermesConnection.answer` before `accepted`, because
  `accepted` turns a 404 that has a `detail` into a refusal without a status.
- Times are epoch seconds as numbers, or null.
- Unknown states, roles and fields must never fail decoding. Skip a single
  malformed row; do not lose the list.

**Run**: `key`, `run`, `title`, `goal`, `state`, `counts {total, done, running,
out, failed, parked, waiting}`, `started`, `updated`, `ended`, `session`, and
sometimes `verdict`. Identity is `key` plus `run`.
States: `running`, `done`, `paused`, `needs_repair`, `stopped`, `cancelled`,
`unavailable`. Verdicts: `verified`, `unverified`, `inconclusive`,
`verify_failed`. In a list, a missing verdict means nothing was judged yet.

**Detail** adds `criteria [{id, text, verdict?: met|unmet|unobserved,
evidence?}]` and `verdict_reasons`, strings such as `criteria_unmet:a,b`.
Reasons are machine codes: do not print them raw.

**Node**: `id`, `label`, `deps`, `layer` (int or null), `state`, `role`
(`build`, `verify`, `review`, ...), `origin`, `category`, `model`, `provider`,
`route`, `route_why`, `child_session`, `attempts [{n, state, started, ended,
summary, workspace?, parked?}]`, `handoff {present, text (Markdown),
truncated}`, `links [{url, kind: pull_request|merge_request}]`, and `parked
{handle, wake_at, wake_asked, parks_left}` when parked.
States: `ready`, `waiting`, `held`, `handed_out`, `running`, `returned`,
`accepted`, `carried`, `repaired`, `failed`, `blocked`, `parked`, `stopped`,
`cancelled`, `superseded`.

**Plan** (`hud.todo`): `status` (`absent`, `established`, `all_done`, `stale`),
`title`, `own_record`, `counts {total, done, active, pending}`, `items [{text,
state: pending|active|done, phase?, depth?, blocked_reason?}]`. Show it only
when it has items, `own_record` is true and the status is not `absent`.

**Words matter.** *Completed* describes a worker, *Accepted* describes its
result, *Verified* applies only to the goal and only when the server's verdict
is `verified`. A finished run without that verdict says "Done, not verified".
A missing model stays blank.

## Screens

### 1. OMH board (sidebar entry "OMH", first in the list, on by default)

- Sections: **In progress** (`running`, `paused`, `needs_repair`) then
  **Recent**, each newest first by `updated`.
- A row: title; one line of goal if it differs from the title; a segmented
  progress bar (done, out, failed, rest); "2 of 5 steps"; relative time; and a
  state chip with a symbol and a word. Colour never carries meaning alone.
- `needs_repair` and failures stand out before anything else.
- Pull to refresh. While the screen is visible and the app is active, refresh
  every 5 seconds if a run is in progress, else every 30. Stop when it is not
  visible, in the background, or the plugin is missing. Never overlap requests.
  A failed refresh keeps the last list and says so quietly.
- States: loading, empty (one sentence on how a run starts, plus **New OMH
  task**), not installed, too old, error with retry, truncated list note.
- **New OMH task** opens a new chat through the existing
  `AppIntentRouter.openNewChat(prefilling:server:profile:)` with
  `/dag-ulw ` as an unsent draft. Offer it only if the server's skill list has
  an enabled skill named `dag-ulw`.

### 2. Run detail (push)

- Header: title, goal, state chip, progress, elapsed or total time, verdict in
  words.
- **What counts as done**: criteria with met, unmet or not checked, and
  evidence when present.
- **Steps**: grouped by `layer`, drawn as a vertical flow that reads top to
  bottom on a phone. Steps in one layer run side by side in time, so show them
  as one group. Each step: state symbol, label, role when it is `verify` or
  `review`, model, duration, and "after A, B" for dependencies. Superseded
  steps are collapsed.
- **Open chat** goes to the parent session through the existing deep link
  route, `HermesDeepLink.sessionURL(for: HermesSessionDestination(...))`.
- Same refresh rules as the board. If the run disappears, say so.

### 3. Step detail (push)

State in words, model and route, each attempt with times and summary, why it is
parked and when it wakes, the handoff rendered with the existing
`MarkdownRenderer`, pull request links, and **Open worker chat** when
`child_session` is present. Text is selectable.

### 4. Inside a chat

- When the chat's session has a run in progress or an own plan with open items,
  show one compact strip above the composer, in the same stack and style as
  `HermesPlanStrip`: title, progress, and the state word if it needs attention.
  Tapping opens a sheet with the run (screen 2) and the plan.
- Read `runs?session=` and `hud?session=` when the chat opens, when a turn
  starts or ends, and every 8 seconds only while a turn is active and the app
  is in front. Stop for the rest of the connection's life after a 404.
- From this sheet a person can prepare a follow-up in the composer, never send
  it: **Continue this run** for `paused`, `needs_repair` or `running`, and
  **Retry this step** for a `failed` step. Texts:
  - `/dag-ulw Continue run <run>. First check omh_dag action=status run=<run>. Keep its goal, scopes and restrictions, and do not redefine the run.`
  - `/dag-ulw Retry <node> in <run>. First check omh_dag action=status run=<run>. If that node is still an open failure, use omh_dag action=repair with one new repair node and a changed strategy inside the original scope. Do not redefine the run or retry unrelated steps.`
  Append to a non-empty draft rather than replacing it, as
  `ChatView.reviewCommentHook` does.

## Look

Dark first. Use the existing theme tokens (`Color(.appCanvas)`, `.appSurface`,
`.appPrimary`, `.appSecondary`, `AppFont`), never raw colours in views. Add an
`omh` colour theme and make it the default:

- dark: canvas `0D0E11`, surface `191B20`, text `F3F4F6`, muted `A4A8B3`,
  border `2A2D35`, accent `ED8CCA`, code `131418`
- light: canvas `FBF9FB`, surface `F2EDF1`, text `1D1A20`, muted `69636E`,
  border `E5DDE4`, accent `A83C80`, code `F2EDF1`

Meaning: running = accent, waiting on someone = yellow, failed = red, done =
green, the rest neutral. No gradients behind text, no stacked outlined cards,
no decoration that delays reading. Motion only for state changes.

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
