# Review: #214 index migrations in anger — PR #259

Reviewed against the acceptance criteria of #214. The plan (`docs/plans/issue-214.md`) was used for context only. The diff is `master...HEAD` (712054c), 7 files, no file under `Sources/`, `Tests/` or `Plugins/`.

**How the review probed the PR** (no Docker, as instructed):
- **Transcript authenticity.**
  - The two `mongosh` ObjectIds in the transcript decode to 21:47:45Z and 21:47:57Z. Each falls between its neighbouring `logs --since` stamps (21:47:44/21:47:48 and 21:47:50/21:47:58).
  - The `diff -u` header mtime of the archived M2 tree (15:27:20) is the commit time of prose-swift `6680dc7`.
  - The script's mtime (16:46:35) precedes the header's date line (21:46:41Z), and the transcript's mtime (16:48:03) matches the last stamp.
  - The script's section order matches the transcript's.
- **Output order.** Every transcript block matches the order `IndexReport.lines` produces in `Sources/CumulusData/IndexPreparer.swift`.
- **README against transcript.** Every claim in the README was checked line by line against the transcript.
- **Side deliverables.** #257, #258, the #212 comment and the notes on epics #21 and #22 were read with `gh`.
- **Baseline.** prose-swift facts were checked with read-only `git log`/`git show`: `6945fce` is the parent of the `g auth` commit `7368fdc`, the M1 `compose.yaml` publishes no mongo port, and `bin/demo-m1` ends with `down -v`.
- **Script.** `bash -n` passes on the probe.

**Verdict: nothing blocks merge.** The README says what the transcript shows, and the gap issues are accurate against the code and docs. Three non-blocking items are about claims that go further than what was run.

## Acceptance Criteria

- [x] **A scripted probe under `docs/demos/m2/` starts from the M1 deployed database, deploys the M2 image, and records what `db prepare` prints and what the container does.**
  - Script: `docs/demos/m2/index-migrations/probe`. Transcript: `transcript.txt`.
  - The M1 database is rebuilt, not reused, because `bin/demo-m1` removes it. S0 (transcript :42-109) shows ten creates and the M1 demo's seed counts (`docs/demos/m1/transcript.txt:3468`). The README says so openly.
  - **New indexes:** S1, transcript :111-175. Two creates, container running, `/up` 200, then `nothing to do` on restart and under `--check`.
  - **A changed index, forced by editing a declaration:** both edits are printed as `diff -u` at :13-35.
    - Keys (S2a, :293-391): two creates plus an `undeclared` line, exit 0, then `--prune`.
    - Options (S2b, :461-587): a conflict, container exit 1, `up -d` exit 0, then `--check`/`--force` recovery.
    - Refused rebuild (S2c, :657-743): `--force` drops the index and the create fails.
  - **A unique index over duplicate data:** S3, :813-891. E11000, exit 1, no `sessions` collection afterwards, then recovery.
- [x] **Each surprising outcome becomes a filed `kind:gap` issue, linked from the M2 ledger.**
  - #257 (`area:cli`, `kind:gap`) and #258 (`area:odm`, `kind:gap`) are open. They have no milestone, like #245.
  - `docs/issues/m2/README.md:130-131` has a box for each, and #214 is ticked at :128.
  - Both issue bodies were checked against the code:
    - #258: `IndexPreparer.prepare` runs the drops loop before the creates loop with no rollback, and the sentence quoted from `docs/cli/db-prepare-output.md` is verbatim.
    - #257: the template README's Deploy section says only "idempotent and never drops anything", and the doc's "Container start (#119)" section still says the Dockerfile has no entrypoint.
  - One outcome is listed under "Surprises" but not filed: stop-then-start makes a failed prepare an outage. It is recorded on epic #22 (comment 7497205993) with reasoning. That is acceptable, since M5 stays coarse, but it is a judgment call the approver should see.
- [x] **A decision on session expiry, recorded on #212.**
  - Lazy deletion only. The comment is https://github.com/nwwatson/cumulus/issues/212#issuecomment-7497200879 and it sits on #212.
  - Its citations hold:
    - `prose-rails/app/controllers/concerns/authentication.rb:29-31` destroys the expired session.
    - The generated `Session.resume` deletes on resume (`Sources/cumulus/AuthTemplate/app/models/Session.swift:61-66`).
    - PRD §4.5 names the TTL cache store.
    - The "Cache store: TTL-indexed collection" item is on epic #21, as the comment says, not on #20.
  - No TTL gap was filed, which is what the lazy branch of the criterion asks for.
  - The epic #21 note exists (comment 7497341046).
  - S4 (transcript :177-223) backs the stopgap: a hand-made TTL index is reported as `undeclared … with expireAfterSeconds` and kept.

## Blocking

None.

## Non-blocking

1. **"`up -d --wait` does notice" is shown for one case only, and it depends on timing.**
   - **Where:** `README.md` S2b ("With `--wait`"), and #257's "perhaps `docker compose up -d --wait` as the documented deploy command".
   - **What was run:** `--wait` ran once, in S2b (transcript :506-515), where the conflict ends the container in well under a second. It was never run for S3.
   - **Why it matters:** the `app` service has no healthcheck. As I understand compose (not probed here), `--wait` then accepts a container that is merely running when it polls. A unique index build that fails after seconds on a large collection would pass `--wait` and then exit.
   - **Fix:** say in the README and on #257 that `--wait` was shown for the instant-conflict case only, and that making it reliable needs an `app` healthcheck on `/up`. Whoever picks up #257 should not document `--wait` alone.
2. **#257 says "an operator following the generated README cannot predict any of this", but the README's command was not the one probed.**
   - **Where:** #257 "Why it is a gap"; `Sources/cumulus/AppTemplate/README.md:138-140` documents attached `docker compose up`; the probe ran `up -d`.
   - **Why it matters:** attached, the `conflict`/`error` lines land in the operator's terminal. The gap is still real, because the README says nothing about a failed prepare or how to recover, and any real deploy is detached. The issue should say which command is silent, so the fix addresses the right one.
   - **Fix:** one comment on #257: the silent case is the detached form; the attached form was not recorded.
   - The planner memory repeats the claim ("invisible to the deploy command the generated README gives").
3. **S2c records no recovery, and its inferred one is too narrow.**
   - **Where:** `README.md` S2c ("It stays that way until the data is fixed by hand"), and #258 ("until the data is fixed by hand. Nothing restores the old index").
   - **Why it matters:** S2b and S3 each record a recovery; S2c stops at the second failed deploy (transcript :725-743). Reading `IndexPlan.diff`, redeploying the previous image should recreate the sparse unique index with plain `db prepare`, because no live index of that name is left. That is the operator's fastest way out, and it is neither probed nor mentioned.
   - **Fix:** mark the sentence as an inference in the README, and add the rollback path to #258 as unprobed.

## Nits

- `.claude/agent-memory/issue-planner/project_index_deploy_facts.md` still carries beliefs this PR corrects: the TTL need as "M3's cache store (epic #20)", in the description and the body, and "Pairing not build-verified".
- The plan has no amendment for three departures: cloning prose-swift from GitHub rather than the local checkout, `logs --since` instead of `compose rm -sf app`, and epic #21 rather than #20.
- The cold build times (199/202/194/344 s) and "the M1 pairing built unchanged" rest on an earlier unrecorded run; the recorded run shows cache hits only. The README does say that.
- `README.md` "Every scenario except S1 and S4 starts from a fresh M1 database": S5 also runs on earlier state (S3's). The README does not say how the transcript was captured, or that a re-run needs SSH access to the prose-swift repository. The blank lines in the restart logs (:169, :193, :355) and after each exit-1 `compose run` (:535, :703) are unexplained.
