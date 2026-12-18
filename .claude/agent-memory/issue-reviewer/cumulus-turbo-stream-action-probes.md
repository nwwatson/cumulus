---
name: cumulus-turbo-stream-action-probes
description: Checklist for a PR that adds a TurboStream action (first was #578 / issue #568, `remove`, clean) — what to read, which tests pin what, ADR 0063 wording trap
metadata:
  type: project
---

PR #578 (#568, `TurboStream.remove`, 2026-12-17) was clean: no Blocking, no Should Fix.

**Why:** ADR 0063 decision 1 pre-authorises `prepend`, `update`, `before`, `after` too, so the
same small PR shape will come back.

**How to apply:** for the next action PR, check these in order.

- The vendored Turbo file (`Sources/cumulus/AppTemplate/vendor/javascript/turbo.min.js`) is the
  oracle for what the element must look like. Grep the action's method and `get templateElement`.
  `remove` never reads the template; every other action does.
- ADR 0063 decision 1 says "one more case with the same rendering". `remove` has no `<template>`,
  which the issue's criterion required. Criterion wins; do not ask for an ADR edit
  (see [[cumulus-review-workflow]]).
- `FormOutcome.streamResponse` and `Streams.broadcast` only loop over `TurboStream.render`, and
  `StreamRecording.received()` goes through `RenderedTurboStreams`. So an action needs changes in
  `TurboStream.swift` and the `RenderedTurboStreams` scanner only. The scanner does not validate
  action names; an action with a template reads back with no scanner change.
- Row check for `notStreamsThrows`: ask of each new row whether it also throws on master. Only a
  row that parses on master pins the new branch.
- Docs that list the actions: the `TurboStream` type comment and the "Only `TurboStream.append…`"
  sentence in `.claude/skills/cumulus-conventions/SKILL.md`.
- A targeted `swift test --filter` over the four stream suites creates no Mongo database, so
  there is nothing to drop afterwards.

Related: [[cumulus-sse-broadcast-probes]], [[cumulus-api-token-port-probes]].
