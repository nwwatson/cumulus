---
name: cumulus-log-delivery-boot-probes
description: How PR #354 (issue #324, ADR 0052 — `.log` boot refusal once a sender is set, generated Entrypoint catches `app.execute()`) was reviewed — no Blocking; what to check on later boot-refusal PRs
metadata:
  type: project
---

PR #354 (#324, 2026-12-10) had no Blocking; three non-blocking. Graded by
reading plus `swift test --filter LogDeliveryBootTests` (12 tests, Mongo-free,
milliseconds after the build).

**Why:** the next boot refusal (a third `LifecycleHandler` copying
`BaseURLBootHandler`) and any PR touching the generated `Entrypoint.swift`
meet the same edges.

**How to apply:**

- The owner narrowed the criterion at the plan gate (ADR 0052: refusal only
  when `defaultFrom` is set). Grade "met as narrowed"; do not reopen it.
- "Exactly as the base-URL refusal does" is checked by putting the two
  `didBoot` guards side by side (`Sources/CumulusCore/BaseURL.swift`): same
  environment test, same `AssetBootHandler.isAssetsCommand`, same
  install-once storage key.
- Mutant reasoning by reading was enough: each guard clause has one test that
  dies without it (cleared sender, `testing` argument, assets arguments,
  SendGrid boot). The no-sender test never installs the handler, so it does
  not pin the `defaultFrom != nil` clause; the set-then-cleared test does.
- When the generated `Entrypoint.swift` changes, grep framework comments that
  describe it. `Sources/CumulusData/DatabaseCommands.swift` (`db prepare`
  `run`) still said the generated `Entrypoint.main` rethrows.
- Apps generated earlier keep their old entrypoint: prose-swift's
  `app/Entrypoint.swift` still had the bare `try await app.execute()`, so a
  boot refusal there still traps. Check whether a port follow-up was filed.
- Check the port for the new refusal's blast radius before calling it a
  break: prose-swift's `configureMail` already sets SendGrid in every
  environment but development and testing, so #354 did not affect it.
- The branch was behind master by an ADR (0050) in the README index;
  `git merge-tree --write-tree HEAD origin/master` printed a tree, so no
  conflict. Run it whenever the ADR index is touched.
- zsh: `grep --include=*.md` without quotes fails with "no matches found".

Related: [[cumulus-mail-delivery-probes]], [[cumulus-sendgrid-delivery-probes]],
[[cumulus-deliver-later-probes]], [[cumulus-generator-probes]].
