---
name: cumulus-admin-layout-port-probes
description: How the #217 admin layout port (prose-swift PR #12 + cumulus PR #252) was reviewed, no Blocking — read-only scratch-copy recipe, the filter-wiring mutant that survives, current_page? facts to re-check when #218 adds sidebar links
metadata:
  type: project
---

#217 (2026-12-07): no Blocking, one Should Fix, three nits. About 15
minutes, most of it one cold build.

**Why:** #218 adds links and pages to the same layout, filter and tests,
and the same checks apply to every later admin page.

**How to apply:**

- **Read-only review of prose-swift:** `git archive <head>` into the
  scratchpad, `sed` the manifest's `path: "../cumulus"` to the absolute
  main checkout, `swift build --build-tests` (about 90 s), probes in a
  `ZZProbeTests.swift` using `AdminTestDatabase.withApp` +
  `AdminBrowser` and `--filter ZZProbe`. Print the whole body once; it
  answers most markup questions. Delete the copy afterwards (disk).
- **A value set by a filter and read by a layout needs a request-level
  assertion.** `Current.pagePath.value = ""` in `LoadAdminLayout`
  survived all 48 tests: the static helper had a unit test and the
  layout tests set the value through `AdminScope`. Re-run this mutant on
  #218 and ask the same of any new `Current` value.
- **Rails `current_page?`:** false for non-GET/HEAD (ported), strips a
  trailing slash from both sides (not ported: `/admin/` shows Home
  inactive), and compares the full path only when the link itself has a
  `?`. The Published/Scheduled/Drafts sub-links are `?status=` links, so
  they need the query; `Current.pagePath` has none.
- **Mutants that the tests catch,** so no need to repeat: flash order,
  sort key, published-only query, meta tags removed, sidebar name.
- Hand-off comment on #218 was posted and complete; #251 filed; planner
  memory matched the code. The recurring process gaps did not recur.

Related: [[cumulus-auth-port-probes]], [[cumulus-port-layout-probes]],
[[cumulus-port-page-probes]].
