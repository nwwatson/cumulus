---
name: cumulus-subscriber-port-probes
description: How prose-swift PR #19 (cumulus #307, subscriber signup, magic link, subscriber session) was reviewed on 2026-12-10 — one Blocking (production boot needs mail settings compose.yaml never passes), the built-binary boot probe, and what #308/#310 reviews should re-check
metadata:
  type: project
---

prose-swift PR #19 (cumulus #307, ADR 0041 d2/3/5/6) reviewed 2026-12-10,
after it had already merged (755a151). One Blocking, deploy-side; the
magic-link, cookie and form-token code was sound by reading.

**Why:** #308 (unsubscribe), #310 (newsletters) and #314 (M3 demo) build on
the same files, and the Blocking recurs in shape: a port adds a
"refuse to boot without X" guard and nothing production-shaped is run.

**How to apply:**

- **Any new boot-time `throw` in `configureServices` breaks `docker compose
  up`** unless `compose.yaml`, `bin/demo-m1` and the README's Deploy section
  gain the variable. The image's entrypoint runs `./App db prepare` under
  `set -e`, and every command boots `configureServices`. `bin/check` cannot
  see it: `SeedsTests.withSeededApp(environment: .production)` switches the
  environment *after* `configureServices`. Probe in seconds with the binary
  `bin/check` left behind: `env -u SENDGRID_API_KEY -u MAIL_FROM
  VAPOR_ENV=production SECRET_KEY_BASE=$(openssl rand -hex 64) APP_URL=…
  MONGO_URL=… ./.build/debug/App db prepare --help; echo $?` (exit 1, message
  logged at WARNING). Then `grep -n VAR compose.yaml bin/* README.md`.
- **A merged PR has an empty `origin/master...HEAD` diff.** Diff the merge
  commit's first parent against the branch head (`git show --no-patch
  --format=%P <merge>`), and say in the report that the PR is merged, so
  findings are follow-ups.
- **The claim predicate is unpinned.** `useAuthToken` clears the digest with
  `where(id, authTokenDigest == digest).updateAll`; every test reuses a link
  sequentially, where the first lookup by digest already returns nothing. A
  mutant that drops the digest from the claim filter survives (by reading).
  Ask for a concurrent test (N tasks, one token, exactly one non-nil).
- Rails facts settled here, do not re-derive: an unsubscribed subscriber can
  still use a link and gets the "signed in" notice, then the next request
  drops the cookie (same in Prose); expiry boundary is inclusive at exactly
  15 minutes (same); Prose's comment area shows the comment form to a
  signed-in *admin* too (`identity_signed_in?`), the port shows them the
  subscribe prompt until M4; the reading-list page also carries the form and
  is not ported.
- Accepted by ADR, not findings: the raw token sits in `cumulus_jobs` until
  the mail is sent (ADR 0042 consequences); no rate limit (0041 d7);
  `Current.identity` is M4 (0041 d5).
- `MAIL_FROM=` (empty) passes the port's guard (`from != nil`), unlike the
  key's `!key.isEmpty`.

Related: [[cumulus-auth-port-probes]], [[cumulus-public-form-token-probes]],
[[cumulus-signed-message-probes]], [[cumulus-sendgrid-delivery-probes]],
[[cumulus-deploy-template-probes]].
