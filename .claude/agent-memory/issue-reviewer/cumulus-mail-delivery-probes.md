---
name: cumulus-mail-delivery-probes
description: How PR #326 (issue #298, ADR 0042 decisions 7 and 8 — FileDelivery, Outbox/SentMail.linkPaths, dev mail in generated apps) was reviewed — no Blocking; what was probed and the gaps later mail PRs (#299, #300, #303, #307) will meet
metadata:
  type: project
---

PR #326 (issue #298, 2026-12-09) had no Blocking; two Should Fix.

**Why:** #299 (SendGrid), #300 (`deliverLater`), #303 (`g mailer`) and the
#307 magic-link port build on `Outbox`, `SentMail.linkPaths` and the
generated `tmp/mail` default.

- **AC "firstLink(containing:) … HTML or text part"** is overridden by ADR
  0042 decision 8 (`linkPaths`, HTML only). Grade it met; a test pins that a
  text-only link is *not* found.
- **The generated `.dockerignore` did not gain `tmp/`** while `.gitignore`
  gained `tmp/mail/`; the Dockerfile's `COPY . .` puts dev mail into the
  build stage (not the final image). Raised as Should Fix; check it was taken.
- **Six behaviours were decided in the PR body, not an ADR** (sanitised file
  name with `-2` suffix, timestamp format, 8bit bodies, the `linkPaths`
  reading rule, exact `last(to:)`, second `recording()` replaces). Asked for
  an owner decision on an extends-0042 record; never ask to edit 0042.
- Unpinned: the write-fails branch of `FileDelivery.deliver` (existing
  read-only directory; macOS gives CocoaError 513 and a file path), and the
  1000-collision exhaustion. `href` followed by `#` on the bare origin
  returns nil.

**How to apply:**

- **Check Mongo, then run the gated generator test yourself**: the PR body
  said the planted outbox probe only compiled (no Mongo). With Mongo up,
  `CUMULUS_GENERATOR_BUILD=1 swift test --skip-build --filter
  'NewCommandTests/generatedAppBuildsAndServesThePage'` took 196 s and
  passed, which runs the probe's `linkPaths` assertion in a real app.
- Targeted run: `swift test --filter
  'FileDeliveryTests|LogDeliveryTests|OutboxTests|MailRoundTripTests'`
  (25 tests, sub-second after the build).
- For any new generated-app directory that holds runtime files, check three
  places: `.gitignore`, `.dockerignore`, and `FileSnapshot.watchedPaths`
  (`cumulus dev` watches only `app`, `Package.swift`, `Package.resolved`, so
  `tmp/` never triggers a rebuild).
- `OutboxDelivery` holds the `Application` (a storage cycle);
  Vapor's `shutdown()`/`asyncShutdown()` call `storage.clear()`, verified in
  the checkout.
- The reviewer's constraints still forbid writing the report file even when
  the caller asks for `docs/reviews/pr-N.md`: return it inline and name the
  path.

Related: [[cumulus-review-workflow]], [[cumulus-generator-probes]],
[[cumulus-signed-message-probes]], [[cumulus-deploy-template-probes]].
