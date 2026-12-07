---
name: cumulus-rendered-form-probes
description: How PR #241 (issue #211, ADR 0028 d2/d5 — Date.datetimeLocal, RenderedForm scanner, CumulusTesting product, Reminder fixture form) was reviewed — the scanner probe table, the one silent-direction gap (list-box select), the seven mutants, and what #212/#213/#218 inherit
metadata:
  type: project
---

PR #241 (issue #211, 2026-12-06) was clean in both rounds: r1 no Blocking,
four non-blocking; r2 (71aadfc, plan Amendment 1) no Blocking, three smaller.

**Round 2 state (supersedes the r1 bullets below where they differ):** a
submitted `<select>` whose `size` is `Int` > 1 now throws `.unsupported`;
a changed-values request test exists and is killed by a "valid submit not
saved" controller mutant (10 issues); the combining-mark bug is #242.
Still open after r2:
- `Int(size)` is stricter than HTML integer parsing: `size=" 3"`, `"3 "`,
  `"3px"`, `"3.5"` read as a drop-down (browser: list box) — the remaining
  silent-direction gap, invalid markup only.
- Unpinned: mutants "drop `submits,`" and "`rows > 2`" both survive (tests
  use only `size="3"` on a submitted select).
- `<select multiple size=N>` is refused though `multiple` was modelled
  correctly — a false refusal #213/#218 may meet.
- A fix commit that follows a plan amendment tests exactly the amendment's
  list; mutate the new condition's every clause, not just the whole line.
- PR body went stale after the fix commit (recurs, see
  [[cumulus-type-name-pin-probes]]).

**Why:** #212, #213 and #218 write their form tests on `RenderedForm`, so
its gaps decide what those tests can and cannot see.

- **Grade scanner gaps by direction.** A gap that makes a test fail falsely
  is a nit; one that reports a value a browser would not send is the bug
  the helper exists to catch. Only one silent-direction gap was found:
  `<select size="3">` with nothing selected reports its first option (a
  browser sends nothing, because the fallback needs display size 1).
- False-failure gaps: a reference followed by a combining mark is not
  decoded (`TestBrowser.decodeReferences` walks Characters; the PR named it
  but filed no issue — the unfiled follow-up recurs); `<!-->` swallows up to
  the next `-->`; numeric references and `<template>` are left alone, as
  documented.
- Measured to match a browser: selected+disabled option submits nothing,
  options without end tags, unquoted `value=b/`, `form=` on select and
  textarea, a `<form>` inside another form's textarea, upper-case `type`.
- `unsetFields` skips a `Bool?` holding false (pinned, stated in the PR) and
  a class's inherited properties.
- The request tests strip `X-CSRF-Token` and let the page's hidden field
  pass the check. That is ADR 0032's split, not a second token reader.
- The unchanged-submit request test cannot tell a save from a no-op; no
  test stores a changed value.
- `RenderedFormTests` and `TestBrowserTests` sit in `CumulusCoreTests`;
  there is no `CumulusTestingTests` target.

**How to apply:**

- Mutant recipe (scratch copy via `git archive HEAD | tar -x`, cold build
  83 s, each mutant ~40 s, filter `'RenderedForm|ReminderForm|DatetimeLocal'`):
  `decode` through plain `URLEncodedFormDecoder`; template without
  `selected`; template `name="dueat"`; textarea value on the tag's line;
  422 rendering the stored record; `datetimeLocal` on a local calendar. All
  killed. A mutant that leaves a `catch let` binding unused does not
  compile (warnings are errors).
- Check `date +%Z` before trusting the UTC tests: on a UTC machine a
  local-calendar helper passes them.
- Print the rendered fixture page first; `@if … { selected }` renders as
  `  selected ` with spaces, which the tests' string edits rely on.

Related: [[cumulus-form-decoding-probes]], [[cumulus-form-token-probes]],
[[cumulus-review-workflow]].
