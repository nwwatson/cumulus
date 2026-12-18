---
name: cumulus-mcp-port-probes
description: Review notes for #464 (prose-swift PR #76, MCP endpoint at /mcp, hand-written JSON-RPC) — no Blocking, read-only; size-claim arithmetic, targeted updateAll skips webhooks, shared-operations merge trap with #474
metadata:
  type: project
---

#464 (2026-12-18), prose-swift PR #76 + ledger cumulus#598: no Blocking, six
non-blocking, one merge-order item. Read only; gates were the session's.

**Why:** #467 (AI featured images) and #474 (federation) touch the same
`ApiV1+Operations.swift` and the same featured-image write.

**How to apply:**

- **Do the arithmetic on size claims.** "A 12 MiB image as base64 fits in
  16 MiB" is false: 12 MiB is exactly 16 MiB of base64, and the JSON
  envelope pushes it over. The test sent 12 MiB *of base64* (a 9 MiB image).
  Check README and doc comments against what the test really sends.
- **A targeted `updateAll` on a post skips `updatedAt` and every
  after-write call** (webhooks, later federation). `set_featured_image`
  does this; the admin's image change goes through `save` + `emitWebhooks`.
  For any new direct write, ask which controller-side calls the admin path
  makes and whether the README says "webhooks on each change".
- **Shared operations + a sibling PR that edits the old controller bodies
  = a silent-drop merge trap.** `git merge-tree --write-tree --name-only
  HEAD origin/<sibling>` shows the conflict even when GitHub says both are
  MERGEABLE. Keeping the thin controller drops the sibling's calls with no
  compile error; name the functions the calls must move into.
- **Golden oracle may not run in the reviewer's shell** (rbenv Ruby 3.3.6
  has no `mcp` gem; the fixture was made with Ruby 4.0.10). Fallback that
  worked: grep every Rails `description` string into the golden, compare
  the registry order and the `annotations(...)` calls by hand.
- A 413 test that streams 17 MiB and checks the status cannot tell early
  refusal from collect-then-refuse; the property lives in cumulus
  `DeferredBody.collect` (`collect(max: limit + 1)`).
- `RequireApiToken` answers a missing header "Missing or invalid
  Authorization header", not "Invalid API token"; an AC that names one body
  for all three token states is met in spirit, say so.
- Rails facts used: `Base64.decode64` never fails and takes unpadded
  input (Foundation needs padding); Active Storage `attach` touches the
  record, which should run `after_update_commit` (unverified, no Rails run).

Related: [[cumulus-rest-api-port-probes]],
[[cumulus-rate-limit-test-seam-probes]],
[[cumulus-multipart-upload-probes]], [[cumulus-fresh-db-default-probes]].
