---
name: cumulus-index-deploy-facts
description: Facts for planning anything about `db prepare` at deploy time, TTL indexes, or a probe that deploys one prose-swift version over another's database — compose `up -d` exits 0 when the app exits 1, key change vs option change in IndexPlan, no TTL in Index (the M4 cache store, epic #21, is the named need), prose-swift has no M1 tag (baseline pairing), shared-machine scratch rules
metadata:
  type: project
---

Planned #214 on 2026-12-07; corrected after the PR #259 review (cumulus e63858f, prose-swift 6680dc7). Re-check before citing.

**Probed (Docker 29.8.2, compose 5.6.0, busybox service that exits 1):**
- `docker compose up -d` exits **0** when the service exits 1 at once; `compose ps` (no `-a`)
  prints nothing for it; `ps -a` shows `exited 1`; `up -d --wait` exits 1 with
  `container … exited (1)`. So a failed entrypoint `db prepare` is invisible to a detached
  `up -d`. The generated README documents attached `docker compose up`, which #214 did not
  record. `--wait` was shown only for an instant exit; with no `app` healthcheck a slow
  failure may pass it (understood, not probed). The generated compose has no `restart:` and
  no app healthcheck.
- `mongo:8` ships `mongodump` beside `mongosh`.

**Read (IndexPlan/IndexPreparer):**
- Index names derive from keys, so a **key change is a create plus an `undeclared`** (exit 0,
  the line repeats every boot); only an **option change** (`unique`/`sparse`) under the same
  keys is a `conflict` (exit 1). Creates still run beside a conflict.
- A server refusal stops the run; later collections are untouched. `--force` drops before it
  creates with no rollback, so a refused recreate leaves neither index (unpinned, undocumented
  as of #214's plan).
- `Index` has only `init(_:unique:sparse:)` and `.text`. `expireAfterSeconds` is a live-only
  option name (`LiveIndex.options`); a hand-made TTL index is `undeclared … with
  expireAfterSeconds` and kept by plain prepare. No ADR covers TTL on `Index`; the named need
  is the cache store's "TTL-indexed collection" item on epic #21 (M4; PRD §4.5, ADR 0003).
  #214's plan said epic #20 and M3; that was wrong.
- Prose has no session TTL or sweeper (`session.rb`, `authentication.rb:29-31`,
  `config/recurring.yml`); `g auth`'s `Session.resume` ports the lazy delete.

**Cross-repo:**
- prose-swift has **no tags**. Last M1 commit `6945fce` (2026-11-30); cumulus of that moment
  `d3bd1d0` (#127 merge), last M1 cumulus commit `720ce3e`. The pairing `6945fce` + `d3bd1d0` builds
  unchanged (#214's probe, PR #259). The cold build was an earlier, unrecorded run; the
  recorded transcript shows layer-cache hits only.
- prose-swift's index declarations for the six M1 collections were unchanged from `6945fce`
  to `6680dc7`; M2 only added `users.email_1` and `sessions.token_1`, registered last.
- All four seeded identities have a handle.

**Shared-machine rule (from the orchestrator):** when another session works in prose-swift
or the main cumulus checkout, a plan's probe uses `git clone --no-hardlinks` / `git archive`
into a scratch dir (never `git worktree add`, `fetch` or `checkout` there), compiles only
inside `docker build`, and uses its own compose project, image tags, port and database name.
Check `docker ps` first: 8080, 8090 and host 27017 were taken.

**Process:** for a `kind:risk` probe issue, the plan gives predicted output per scenario marked
"read, not run", names a positive-control scenario, lists gap *candidates* to file only if
the run confirms them, and forbids fixing them in the same PR. One-off probe scripts live
beside their transcript under `docs/demos/m<n>/<topic>/`, not in `bin/`.

**Why:** the compose exit-status fact and the key-vs-option split decide what an operator
sees; the missing tag and the scratch rules cost the most exploration.

**How to apply:** cite for #219 (M2 demo deploys over an older database), any gap filed from
#214, the M4 TTL/cache design (epic #21), and M5 Kamal deploy work. Related:
[[cumulus-hotwire-vendoring-and-docker-facts]], [[cumulus-port-repo-facts]],
[[cumulus-odm-write-facts]], [[cumulus-database-boot-facts]].

**Index coexistence facts (probed 2026-12-08 planning #258; `mongo:8` = 8.2.6, mongosh in a throwaway container):**
- No index rename exists. The server's index *signature* is keys + `unique` + `sparse` +
  `partialFilterExpression` + collation. Same keys under another name: allowed when the
  signature differs, refused 85 when it is identical, and refused 85 ("equivalent index …
  different name and options") when only a non-signature option differs (TTL, `hidden`).
  Same name, other spec: 86.
- A "proof" index — declared keys/`unique`, other name, filter `{ _id: { $exists: true } }` —
  coexists with every old shape and with the declared index, refuses exactly what the declared
  build would (E11000 message names the proof index), leaves nothing behind when refused, and
  enforces uniqueness while the old index is gone.
- `sparse` + `partialFilterExpression` is refused (67). An `$exists` filter imitates sparse
  except for a dotted path through an array of subdocuments (sparse unique passes, the filter
  build is refused) — do not use it as a proof. A second text index is refused (67) whatever
  its name or filter.
- `createIndexes` accepts a raw `listIndexes` document (with `v`, expanded collation, TTL,
  `hidden`, text settings) and relists it identically — the way to restore a dropped index.
- Data can refuse non-unique builds too: 171 parallel arrays; text: 17262 unknown `language`
  value. Index names of 300+ characters are accepted. Re-creating an identical index is
  `ok: 1` with a note.
- Driver (read): `CreateIndexes.Index.partialFilterExpression` exists; `executeEncodable` +
  `assertOK()` are public and throw `MongoGenericErrorReply`.
- #258's plan: proof-first for non-sparse ascending indexes, restore-on-refusal for sparse and
  text, proof name `cumulus_prepare_<name>`. Check `IndexPreparer.swift` for what merged.
- mongosh `db.runCommand` throws on `ok: 0`; wrap probes in try/catch. Another session's
  `mongo:8` may hold host 27017 — probe in your own unpublished container.
- A `kind:gap` issue found by a probe (not a port) names no Prose file; the transcript it
  cites is the source of truth. Flag that in Understanding and proceed.

**Shared live index and replacement order (probed 2026-12-08, 8.2.6, amending #258 after the PR #265 review):**
- One live index can be the conflict of at most two declarations: one by name, one by keys
  (or text-to-text). Names derive from keys, so the by-name one always has other keys.
- The by-name declaration must be created last: created first it takes the live name and a
  refused sibling's put-back fails with 86. In the other order the put-back is accepted (name
  free), or refused 85 only when the sibling already covers the keys.
- A put-back of a raw listed index beside an index with the same keys and different
  `unique`/`sparse` is accepted.
- Swapped names (live `a_1 {b:1}`, `b_1 {a:1}`; declared `a_1`, `b_1`): proofs pass, the
  first create is refused 85 by the other live index, the put-back is accepted. The proved
  swap cannot resolve it (master's drop-all-then-create-all could). Flagged, not fixed, in
  the #258 amendment — check whether a follow-up issue exists.
- A proof passes and the create is still refused (85) when an undeclared index holds the
  declared keys under another name: the deterministic way to stop with a proof outstanding.
- Review-amendment habit that paid off: walk every refusal point of the new order in a table
  (state at refusal, put-back outcome), and give the implementer a mutant list per new test.

**Compose visibility, completed (probed 2026-12-08 planning #257; Docker 29.8.2, compose v5.6.0, busybox services, no healthcheck):**
- `up -d --wait` on a service that runs 6 s then exits 1: prints `Waiting`, `Healthy`,
  **exits 0 after 1 s**. So `--wait` catches only an instant exit; without an `app`
  healthcheck the reliable gate is `GET /up` (answers only after prepare and listen).
  The runtime image has no curl, so a healthcheck is its own design question.
- Attached `docker compose up` with a failing service beside a running one: the service's
  lines print, then `app-1 exited with code 1`, and compose keeps running the other service.
- `--check` cannot diagnose duplicate data (prints `would create`); the dup key is only in
  the `error` line of the container log. A doc that sends operators to `--check` must say so.
- `NewCommandTests.generatedFilesNeverPassPruneOrForce` scans the README too. #257's plan
  narrows it: the README's "When `db prepare` fails at start" section is cut out before the
  scan (operator instruction, not a startup path); `--prune` stays forbidden everywhere.
  Check the test for what merged before planning any README text that names either flag.
- The template README is token-substituted like every template file; tests pin the
  generated copy (app `hello`), and `NewCommandTests` has a `#filePath` `repoRoot` for
  reading repo docs.
- zsh does not word-split `$P` holding `-p name`; set `COMPOSE_PROJECT_NAME` instead.
- Read an issue's comments before planning: #257's owner comment overrode the body's
  `--wait` suggestion.

**Review of PR #272 (amended 2026-12-08):**
- `String.write(to:atomically: true)` over an existing executable keeps its mode on macOS
  and resets it to `0644` on Linux (status 126, `Permission denied`). A test that rewrites
  a stub script must set `posixPermissions` after every write; a plan that adds such a test
  needs a `swift:6.2-noble` run of the suite as a numbered step, since the macOS gate is
  green either way.
- An exemption cut "from a `###` heading to the next `## `" swallows everything after the
  subsection in its parent. Put an exempted subsection last in its parent, cut at the
  nearer of the next `## `/`### `, and pin text that must stay outside the cut.
- `db prepare` summary lines: `N conflict(s); rerun with --force …` and
  `N declaration conflict(s); fix the models (no flag resolves it); nothing was written`.
  Neither is reliably the last line (`--check: N change(s) pending` / `created N` follow),
  so docs must not say "the last line". `--force` does not resolve a declaration conflict
  and drops live-only options (TTL, partial filter): operator docs that name `--force`
  must point at "Per-index lines" as well as "How `--force` replaces an index".
- Compose loads `compose.override.yaml` by default; never tell a reader to append `-f …`
  to a subcommand (`logs app -f` is `--follow`).

**App healthcheck and `--wait` semantics (probed 2026-12-08 planning #275; Docker 29.8.2, compose v5.6.0):**
- The runtime image (`ubuntu:noble`) has bash 5.2.21 with `/dev/tcp`, plus `grep`, `head`,
  `timeout`, `ps`; no `curl`, `wget`, `nc`. A bash script (`exec 3<>/dev/tcp/127.0.0.1/8080`,
  `printf 'GET /up HTTP/1.1\r\nHost: …\r\nConnection: close\r\n\r\n'`, `read` the status
  line, prefix-match `HTTP/1.1 200 `) works against a real Vapor app and on macOS bash 3.2.
  The status line ends in `\r`; Vapor answers HTTP/1.0 requests with an HTTP/1.1 line.
- apt `curl` on noble (after `ca-certificates tzdata`): 15 packages, 6447 kB.
- With a healthcheck, `up -d --wait`: a container that **exits** before healthy ends the wait
  with exit 1 `exited (N)` at any moment (inside the start period too); past
  `start_period` + retries it exits 1 `is unhealthy` while the container **keeps running**;
  healthy → exit 0. So a slow legitimate prepare past the budget is a false failure.
- `restart: unless-stopped` + a failing service: `--wait` still exited 1 (3/3 runs) but said
  `is unhealthy`, and the container loops (`RestartCount` grows). Never add `restart:` to
  hide-prone templates without re-probing.
- Override files merge single healthcheck keys and accept `disable: true` (a clean
  with/without control for a probe). `docker compose config` on a generated compose file
  needs no image.
- A running container built from the template shape is a cheap real-Vapor target for
  read-only `docker exec` probes (check `docker ps`; it belongs to another session).
- The stock template `Note` index is non-unique, so no data makes its build fail; a
  real-image "late refused build" needs a scratch edit to `unique: true` plus a large
  seeded collection with one duplicate.
- Check `gh pr diff <sibling>` for the exact hunk before choosing an insertion point in a
  shared template file: three unchanged lines between two insertions merge cleanly.

**Blocked replacements (probed 2026-12-08 planning #269; local `mongo:8` and `cumulus-test-mongo` both reported 8.3.17, not 8.2.6 — check `db.version()` before citing a version):**
- `IndexPlan.diff` records ONE live index per conflicting declaration (by name if any, else
  the first by keys). A second live index holding the declared keys is invisible to the plan:
  if it is another replacement's live index it blocks the create with 85 (swap, three-cycle,
  and an open chain declared blocked-first — live `a_1 {b}`, `b_1 {c}`, declared `b`, `a`);
  if it is undeclared it blocks forever unless `--prune` is added (`ForceBlocked` pins that).
- Dropping every such "blocker" just before the create resolves swap, 3-cycle and chain with
  no ordering or cycle detection (all sequences accepted). A put-back is accepted while a
  proof of another index stands. After a later create is refused, an earlier-replaced
  by-name index cannot go back (86, name taken) — plans define "settled" (all its
  replacements created) and never put a settled index back.
- A same-keys index with a different `unique` does not block (accepted); with only a TTL
  difference it does (85, other wording: "An equivalent index already exists with a
  different name and options"). The planner has option names, not values, so it cannot
  predict which — treat every same-keys replaced index as a blocker.
- #269's plan: blocker rule + `IndexReport.restore` becoming a list. Check
  `IndexPreparer.swift` for what merged.
- When the orchestrator lists fewer plan sections than the agent template, write the full
  template (Understanding and Risks included).
