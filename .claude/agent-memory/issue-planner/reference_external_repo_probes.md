---
name: external-repo-probes
description: How to take dated maintenance evidence on third-party repos from this machine — gh token is SAML-blocked on the `mongodb` org (use unauthenticated curl/git ls-remote); mongo-swift-driver is archived (2023-08-28), so PRD §6's named fallback is dead
metadata:
  type: reference
---

`gh api repos/mongodb/...` returns HTTP 403 "Resource protected by
organization SAML enforcement" for this user's token (probed 2026-09-29).
Unauthenticated `curl https://api.github.com/repos/<org>/<repo>` (fields
`archived`, `pushed_at`), `…/releases/latest`, `…/commits?per_page=1`, and
`git ls-remote --tags https://github.com/<org>/<repo>.git | sort -V` work
without a token and are what a plan should tell an implementer to re-run.
`orlandos-nl/MongoKitten` is readable through `gh api` normally.

Fact worth knowing before citing PRD §6: `mongodb/mongo-swift-driver` is
archived (last push 2023-08-28, "Swift halt development announcement";
last release v1.3.1, 2022-05-03) and its README points back at MongoKitten.
#109's plan (`docs/plans/issue-109.md`) records this in ADR 0015 and a
one-line PRD §6 correction; any plan that says "fall back to the official
driver" is wrong.

**How to apply:** when an issue asks for "maintenance status checked on the
day", run the curl/ls-remote set above, timestamp with `date -u`, and paste
the raw fields into the plan so the implementer transcribes rather than
re-discovers.
