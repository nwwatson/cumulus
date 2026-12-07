---
name: cumulus-auth-port-probes
description: How the #216 auth port (prose-swift PR #10 + cumulus PR #247) was reviewed, no Blocking — baseline-regeneration check, scratch-copy mutant loop for prose-swift, the importer-vs-write-on-GET interaction, the seeded-admin-in-production hazard, and a flaky prose-swift test to discount
metadata:
  type: project
---

#216 (2026-12-07): no Blocking, five Should Fix. First port that starts
from generator output, so two checks were new.

**Why:** #217 and #218 build on the same files and the same admin group;
#213's scaffold port will use the same "baseline commit + divergence
table" shape.

**How to apply:**

- **Baseline claim ("commit X is the unedited generator output").**
  `git archive <base>` into the scratchpad, move aside whatever the
  generator refuses on, run the built `cumulus g …` from the main checkout's
  `.build/debug/`, then `diff -rq` against `git archive <baseline>`. Only
  the printed-step files and the hand-merged file may differ. Under a
  minute.
- **Scratch copy for probes and mutants.** `git archive <head>`, `sed` the
  manifest's `path: "../cumulus"` to the absolute main checkout, `swift
  build --build-tests` (about 100 s cold), then a python loop that asserts
  one anchor match, backs up, replaces, builds, runs `swift test
  --skip-build --filter AuthTests --filter AuthFormTests --filter
  SeedsTests`, and restores. About 12 s per mutant. Probes go in a
  `ZZProbeTests.swift` using `AuthTestDatabase.withApp` and `--filter
  ZZProbe`.
- **A filter on an outer group runs before the inner auth redirect.**
  `LoadAdminSite` creates a `SiteSetting` on any unauthenticated `GET
  /admin`. The importer refuses a database where any of its six
  collections is non-empty, so a visit before `App import` breaks the
  import. Whenever a port adds a write on a read path, grep the importer's
  `notEmpty` check and `ProseImporter.models`. "Rails does the same" does
  not cover it: Rails has no importer.
- **Seeds are reachable in production** through `--allow-production`, and
  the README's Deploy section tells operators to run it. Any seed that
  creates credentials needs an environment guard or a warning beside that
  recipe.
- **Discount one flake when checking a prose-swift gate claim:**
  `TaxonomyControllerTests.swift:94` fails when a second boundary falls
  between two reads of the computed `HTTP.base`. Check whether it has been
  fixed before citing it. The two `/assets/tailwind.css` failures in
  `PagesControllerTests` are real and local (`app/assets/builds/` is
  git-ignored and empty).
- **Survivors to re-check:** the `try? user.delete` rollback in
  `SetupController.create`, and `redirectUnlessNeeded` on the sign-in POST
  (generated code; asked to be added to #246).
- **AC that misdescribes Rails again:** "via `data-turbo-method`" for
  sign-out; Rails uses `button_to … method: :delete`. Graded met with a
  documented deviation, per [[cumulus-port-page-probes]].
- Setup race probed: two concurrent POSTs give two admins and two
  identities. ADR 0029 lists it as a known gap and Rails has the same
  window, so it is not a finding.

Related: [[cumulus-auth-generator-probes]], [[cumulus-port-layout-probes]],
[[cumulus-form-token-probes]], [[cumulus-review-workflow]].
