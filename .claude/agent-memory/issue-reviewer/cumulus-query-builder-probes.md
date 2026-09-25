---
name: cumulus-query-builder-probes
description: How PR #138 (issue #104, Query/Predicate/terminals/ModelNotFound/compile-fail harness) was verified — the shared-collection flake loop that found the one Blocking, the swiftc typecheck recipe against the built CumulusData module, the Foundation Predicate/SortOrder clash, BSON Document subscript re-append fact, detached Docker recipe
metadata:
  type: project
---

PR #138 (issue #104, 2026-09-25): one Blocking (test flake), otherwise clean.

**Why:** the ODM query surface is now the base for #106/#108/#121/#124, and
the review recipes below are what caught / cleared things.

- **Shared-collection flake loop is mandatory for any PR that adds a
  fixture-route test touching `notes`.** `FixtureModelTests` still calls
  `deleteAll(where: [:])` on `notes`; Swift Testing runs suites in parallel,
  so an insert-then-GET case in another suite fails ~1 in 6:
  `for i in 1 2 3 4 5 6; do swift test --skip-build --filter
  CumulusFixturesTests 2>&1 | grep -E '✘|Test run'; done`. A PR body that
  lists this as a "follow-up" is not enough — it flakes `bin/check` on
  merge. Check whether #138's fix (delete-by-id or `.serialized`) landed
  before trusting the fixture suites again.
- **swiftc typecheck against the real module (macOS, swiftbuild):** script
  in the #138 scratchpad shape — `-typecheck -I <realpath .build/debug> -I
  <debug>/Modules` plus `-Xcc -fmodule-map-file=` for every
  `.build/out/Intermediates.noindex/GeneratedModuleMaps/*.modulemap`,
  `<debug>/*.build/module.modulemap`, and
  `.build/checkouts/*/Sources/*/include/module.modulemap`. ~0.5 s per
  probe; use it to (a) read the negative fixture's real stderr and (b) run
  DX probes (an `import Vapor` file using the API). Linking a runnable
  probe with `-lCumulusData` does not work (static objects); use a scratch
  test in the target for runtime behaviour.
- **Foundation clash, verified:** `Predicate<Post>` and `SortOrder` spelled
  explicitly in any file that imports Vapor (`@_exported import
  Foundation`) fail with "ambiguous for type lookup". Implicit-member use
  (`.in(...)`, `.descending`, operators, `find(... on: req.db)`) is fine.
  Filed as Should Fix on #138 (rename needs an ADR); tests dodge it with
  `CumulusData.Predicate<…>`.
- **BSON `Document` subscript set on an existing key removes the old bytes
  and appends** (`Document+Subscripts.swift:71-83`) — so `Query.sort` on a
  repeated key moves it to *last* priority, not in place. Sort-order
  claims that assume in-place replacement are wrong.
- **Detached Docker recipe (no 600 s tool timeout):** `git archive HEAD -o
  $S/src.tar`, `docker run -d --name X -v $S/src.tar:/src.tar:ro
  swift:6.2-noble bash -c 'tar -xf /src.tar && swift build --build-tests
  && CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x swift test --skip-build
  --filter … ; echo PROBE-DONE'`, then `until docker logs X | grep -q
  PROBE-DONE; do sleep 15; done`. Cold build 313 s. The compile-fail
  harness found the native-build-system module maps on 6.2-noble.
- Refused-port recipe from [[cumulus-database-boot-probes]] still holds:
  every `Query against MongoDB` and `/notes/:title` case skips in <10 ms,
  no `req.db` trap.

**How to apply:** on #106/#108/#121, re-run the flake loop and the
refused-port run; for any new compile-fail fixture, read the negative's
stderr by hand and confirm the error line is the marked one (not an import
line). Related: [[cumulus-review-workflow]], [[cumulus-codegen-probes]].
