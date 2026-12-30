# Handoff: OMH for iPhone

Read this first, then `SPEC.md` (what to build) and `../../AGENTS.md` (code
rules of the project this app is forked from).

## Where things stand

- Done: the unmodified Hermex source (MIT) at upstream commit `9769e95` is
  imported into `omh-ios/`; the macOS build and test workflow is
  `.github/workflows/omh-ios.yml`; real OMH server responses are in
  `HermesMobileTests/Fixtures/OMH/`.
- Not started: every app change in `SPEC.md`. No OMH screen exists yet and the
  app still carries the Hermex name, icon, ids and links.

## Order of work

1. OMH models, REST calls and client, with decoding tests on the fixtures.
2. Board, run and step screens, the sidebar entry, `OMH.xcstrings`.
3. The strip and sheet inside a chat.
4. Fork changes: name, ids, theme, icon, and no traffic to the original author.
5. `OMHScreenshotTests`, then the design review on its PNGs.
6. A short Korean guide: connecting to the computer at home, and installing on
   an iPhone.

Commit after each step. Have the diff of each step reviewed by a different
model from the one that wrote it, and fix what the review confirms.

## Building without a Mac

Windows and Linux cannot build this app. Push to the working branch: the
"OMH iOS" workflow builds it with Xcode 27.1 and runs the tests on an iPhone 17
simulator. On failure, read the job log and the `omh-ios-logs` artifact. Before
pushing, run the checks that work anywhere:

    python3 ci/check_comments.py
    python3 ci/check_test_waits.py

The workflow must also upload the screenshots once step 5 exists.

## Trying it against the real server

Read-only calls to the Hermes server on this computer are fine. Do not restart
it, change its settings, or alter real sessions. For anything that writes, use
one throwaway session and delete it afterwards.

## Limits

- Work only on the current branch. Open no pull request unless the owner asks.
- Commit no credentials, server addresses or personal details: this repository
  is public.
- Report only checks that really ran.
