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
