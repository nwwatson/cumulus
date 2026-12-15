---
name: cumulus-milestone-demo-review
description: How PR #263 (issue #219, the M2 milestone demo — curl script, transcript, screenshots, linux-tests.txt) was reviewed without running Docker; the checks that worked and the weak spots of demo scripts
metadata:
  type: project
---

PR #263 (issue #219, 2026-12-08) had no Blocking. A milestone demo is a bash
script driving the production image with `curl` and a cookie jar, its
stdout as `transcript.txt`, three screenshots, and a hand-written
`linux-tests.txt`. Reviewed forensically, nothing run.

**Why:** like [[cumulus-risk-probe-transcript-review]], the contract is "the
README says only what the transcript shows, and the script asserts what the
README says it asserts".

**How to apply:**

- **Authenticity without ObjectIds.** `stat` mtimes in the worktree the work
  was done in: script mtime before the header's UTC date, transcript mtime
  equal to the last stamp. Stamps inside the transcript: `logs --since`
  lines, the session cookie's `Expires` (sign-in time + 14 days), the
  printed `publishedAt`, and compose's "Up N seconds" for mongo across the
  two deploys. Production bcrypt cost is 12, so setup and two sign-in
  verifies must fit between the stamps.
- **Page-wide assertions against seeded data.** The seed holds one draft
  post (`an-unfinished-draft`) and one scheduled post. A grep for
  `>Draft</span>` on `/admin/posts?status=draft` passes whatever the demo
  post's badge is. Check every "badge / label / count" assertion against
  what the seed already puts on that page.
- **Absence checks need a positive control in an earlier step** (step 6
  shows the slug in `/`, feed, sitemap before step 7 asserts it gone). Ask
  also for one in the same response (a seeded slug still present).
- **Cleanup by fixed image tag.** `docker rmi <fixed tags>` in an EXIT trap
  runs even when the script failed before building, so it removes images an
  earlier `REUSE=1` or held run kept. Compose project names carry the pid;
  image tags do not.
- **Gaps in the side log.** `linux-tests.txt` recorded a compiler warning in
  prose-swift's tests that no issue covered. Read every parenthesis in a
  curated log; the gap list is written from the transcript and misses them.
- **One-browser claims.** "A browser can sign in over http://localhost with
  `Secure` `__Host-` cookies" was shown for Chromium only; Safari is known
  to refuse them.
- **Not a gap:** `prose prose-lg` on the post body does nothing in
  prose-swift, and nothing in prose-rails either (neither loads
  `@tailwindcss/typography`), so tight paragraph spacing in a screenshot is
  parity. The admin's `datetime-local` value is GMT by design (#218).
- The M1 demo itself ran at prose-swift `f012ec0+dirty`; "the M1 demo's
  database" in later ACs means a rebuilt M1 image at `6945fce` + cumulus
  `d3bd1d0`, the pair #214's probe pinned.

The request asked for a report file under `docs/reviews/`; the reviewer's
constraints still forbid it ([[cumulus-review-workflow]]), so findings went
back inline. Uncommitted planner memory in the working tree recurred here.

## PR #387 (issue #314, the M3 demo — real inbox, owner checkpoints), 2026-12-15

No Blocking. Same forensic method, nothing run. What was new:

- **Owner-typed answers are evidence the script cannot check, so check that
  it at least refuses nonsense.** Checkpoint C took `yes` for the mail's
  `Date:` header; the value was hand-appended to `transcript.txt` after
  `demo: ok`. Accepted (owner-reported either way, labelled, 2 s after the
  delivery row) but a hand-edited transcript is outside the script's secret
  scan: grep every changed file for e-mail addresses yourself and list the
  unique ones (allowed: `MAIL_FROM`, `example.com`, `git@github.com`).
- **Authenticity:** the run id is `<pid>-<epoch>`; the epoch must equal the
  header date, and ObjectId hex prefixes (subscriber, label, newsletter, job
  ids) must equal the step stamps. Transcript mtime after the last stamp by
  the length of the hand edit.
- **"built in 3s" after a cumulus commit is not suspicious**: cumulus's
  `.dockerignore` drops `docs/`, so a script-only commit leaves the
  `COPY --from=cumulus` layer cached.
- **Secret checks without printing:** count-only greps of `git log -p --all`
  in both repos for `SG\.x\.y` and 128-hex shapes. A per-run generated
  `SECRET_KEY_BASE` makes the script's own git scan for it true by
  construction; the image scan is the one that means something, and the
  image is gone (`rmi` in the trap) by review time.
- **Restart "during the wait"** ran 96 s before the scheduled time, crossed
  no tick and had no job in flight; it proves schedule state survives, not
  an interrupted send (that is `docs/demos/m3/queue-claiming`, #305).
- **Path-pattern "outside both repositories" checks** miss the main checkout
  when the script runs from a worktree under `.claude/worktrees/`.
- **Parity before filing a fault:** "Delivered to 1 subscribers" is
  prose-rails' wording too.
- Epic close-out is owner-gated: grade the last AC "pending owner" and list
  the remainder (epic body boxes, a still-open issue whose work merged in
  prose-swift, the ledger's "Tick epic" line, `Refs` → `Closes`).
