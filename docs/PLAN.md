# Cumulus — development plan

How the PRD becomes tracked work. [docs/PRD.md](PRD.md) says *what* and *why*;
[docs/adr/](adr/) records settled decisions; this file says *how the work is
organised*. Issues live at
[nwwatson/cumulus/issues](https://github.com/nwwatson/cumulus/issues).

## The ladder

Milestones map 1:1 to PRD §5. Each is a running, deployable artifact with a
demo script, and each has a tracking epic listing its issues.

| Milestone | Epic | Acceptance |
|---|---|---|
| M0 — Compiler + skeleton | [#17](https://github.com/nwwatson/cumulus/issues/17) | clone → `bin/setup` → `cumulus dev` → edited template rebuilds and renders |
| M1 — Public Prose, read-only | [#18](https://github.com/nwwatson/cumulus/issues/18) | prose-swift serves the seeded development content read-only, production-shaped (#127) |
| M2 — Admin CRUD | [#19](https://github.com/nwwatson/cumulus/issues/19) | write and publish a post through the Swift admin |
| M3 — Jobs, mail, subscribers | [#20](https://github.com/nwwatson/cumulus/issues/20) | a scheduled newsletter reaches a real inbox |
| M4 — Interactivity | [#21](https://github.com/nwwatson/cumulus/issues/21) | comment/love flows without full page loads; version restore works |
| M5 — The long tail | [#22](https://github.com/nwwatson/cumulus/issues/22) | Rails Prose can be turned off |
| M6 — Cumulus Guides | [#560](https://github.com/nwwatson/cumulus/issues/560) | a reader follows Getting Started to a running blog unaided; the site is published; every guide sample builds in `bin/check` |

M6 is the one rung not pulled by Prose: it was added by the owner on
2026-12-17 and follows M5. The guides pull it instead, under the same rule
(see PRD §5): a guide that hits a framework gap stops, files the gap, and
continues once the framework is fixed. Its ledger is
[docs/issues/m6/README.md](issues/m6/README.md).

## How deep the backlog goes

**Only the current milestone is expanded into detailed issues.** Later
milestones carry a coarse checklist on their epic until their turn comes.

This is not laziness — it is PRD §5's sequencing rule: *within a milestone,
framework work is pulled by app need — port the app page first, hit the gap,
fix the framework, continue*. Issues written months ahead of the port that
reveals them would be guesses, and stale guesses cost more than an empty
milestone. When a milestone closes, its successor's epic gets expanded.

## Labels

| Axis | Values |
|---|---|
| area | `area:templates` `area:odm` `area:core` `area:view` `area:queue` `area:mail` `area:assets` `area:cli` `area:ci` `area:docs` `area:port` |
| kind | `kind:feature` `kind:api-design` `kind:gap` `kind:risk` `kind:chore` `kind:epic` |
| state | `blocked` `needs-adr` |

`kind:gap` is the one to reach for while porting: when the port reveals
something the framework cannot do, stop, file the gap, fix the framework, then
continue (CLAUDE.md). `needs-adr` means `/design-api` runs before any code.

## Issue anatomy

`.github/ISSUE_TEMPLATE/task.md` encodes the working agreement, so an issue is
pickup-ready cold:

- **Milestone & why now** — the Prose need that pulls it. No named need, no issue.
- **App-developer API** — the code someone writes in the port, *before*
  implementation. Prime directive 1.
- **Rails analogue / deliberate divergence** — and where Swift's compile-time
  machinery makes it different on purpose.
- **Acceptance criteria** — testable checkboxes.
- **Tests** — golden file, Mongo integration, generator-builds-output, or unit.
- **Out of scope** — the anti-speculation fence.

## Working an issue

1. `needs-adr`? Run `/design-api`, land the ADR, then code.
2. Branch, then `/tdd` — Swift Testing, red before green.
3. Template compiler work is `/golden` driven.
4. `/preflight` before every commit: format lint → build → test.
5. PR body names the milestone; CI (lint, macOS, Linux+Mongo) gates the merge.

## Standing risks

Tracked as issues rather than prose, so they cannot be forgotten:

- The template compiler is the critical path — diagnostics
  ([#8](https://github.com/nwwatson/cumulus/issues/8)) and plugin incrementality
  ([#10](https://github.com/nwwatson/cumulus/issues/10)) decide whether the
  ADR-0002 bet pays off.
- The HTML sanitizer is the entire XSS boundary for rich text. It now
  exists: `HTMLSanitizer` in CumulusView
  ([#16](https://github.com/nwwatson/cumulus/issues/16), ADR 0031), built
  before the admin can save post HTML
  ([#218](https://github.com/nwwatson/cumulus/issues/218)). Its adversarial
  corpus (`Tests/CumulusViewTests/Sanitizer/Fixtures/corpus/`) is the
  standing regression suite: every new report becomes a corpus line. The
  round-trip against a real Prose export is not applicable today: no real
  export exists ([#236](https://github.com/nwwatson/cumulus/issues/236),
  closed as not planned). The editor-output check moved to #218. Nothing is
  imported (#476), so the corpus is the whole regression suite
  (`docs/security/html-sanitizer-audit.md`).
- Remaining PRD §6 risks (MongoKitten bus factor, image processing, macro build
  cost, WebSocket Turbo streams) get issues when their milestone is expanded.

## The Prose port

The port lives in its own repo, `../prose-swift` (a sibling of this
checkout, bootstrapped by
[#120](https://github.com/nwwatson/cumulus/issues/120) with
`cumulus new prose-swift --path <cumulus checkout>`,
[#12](https://github.com/nwwatson/cumulus/issues/12)), consuming Cumulus
as a local path dependency. Port tasks are filed here with `area:port`
and indexed in the milestone ledger (`docs/issues/m<n>/README.md`);
the port's own `CLAUDE.md` names this repo as the home of every
framework gap. App code never enters framework targets.
