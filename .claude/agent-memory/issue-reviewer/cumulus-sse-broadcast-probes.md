---
name: cumulus-sse-broadcast-probes
description: How PR #503 (#440, ADR 0071 Turbo Stream broadcasts over SSE) was reviewed — one process Blocking (hand reconnect check not done), what the suite cannot see (no real socket anywhere), unpinned 15 s wiring, token not bound to its route, Vapor facts read from the checkout
metadata:
  type: project
---

#503 (2026-12-16): code clean, one Blocking that is process only. Read-only
review, no test run (both gate slots were busy; the PR's own gate, generator
and noble runs were accepted).

**Why:** #458, #466, #467 and #470 port onto this channel and #466 (AI
chunks) and ADR 0074 add more streamed responses; the same blind spots
will recur.

**How to apply:**

- **A "by hand, recorded in the PR" criterion that the PR body lists under
  "Not done" is an unmet criterion**, even when honestly disclosed and the
  ledger box is ticked. Grade it Blocking and offer the two exits: do it,
  or an owner deferral with a ledger box on the first port.
- **No test in the stream suites opens a socket.** Everything runs through
  `app.testing()` (collects the whole body) or a stub
  `AsyncBodyStreamWriter`. ADR 0071 decision 10 allows that, so it is not
  a finding by itself, but it means a named check about Vapor's real
  behaviour ("a write to a closed peer fails promptly") is pinned only by
  a stub that throws plus a comment recording a scratch probe. Report as
  Should Fix, not Blocking.
- **Constants reached through a `package` setter no test calls are
  unpinned.** `streams.keepaliveInterval` was read by the route but every
  keepalive test called `ServerSentEvents.stream` directly with its own
  interval, so both the 15 s default and the route's wiring survive a
  mutant. Grep the setter's callers before accepting "the interval is
  injected".
- **A `SignedMessage` payload verifies wherever its type is read.** The
  subscription token signs names only, so with two `Broadcasts` routes a
  token signed by one verifies on the other; the "route's filters" half
  of the double authorisation is then whichever route the client picks.
  Harmless with one route (M5); raise it when a second route appears.
- **Vapor 4.122.1 facts read from `.build/checkouts/vapor`** (no probe
  needed): a real HEAD never invokes an async stream body
  (`HTTPServerResponseEncoder.write`, `forHeadRequest`); nothing cancels
  the body task when the client leaves, only a failed write ends it; the
  flash cookie is cleared only when a handler read the flash
  (`flashConsumed`), so a stream GET does not eat it.
- **A branch that merged master mid-review:** `git diff origin/master...HEAD`
  after `git fetch`; compare the stat with the first read (same 43 files
  here) instead of re-reading. Ask whether the gate was re-run after the
  merge.
- The reviewer rule against report files held again though the request
  named a scratchpad path: findings went back inline.

Related: [[cumulus-signed-message-probes]], [[cumulus-bounded-stop-probes]],
[[cumulus-milestone-demo-review]].
