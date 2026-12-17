# Issue #536: Gap: a purge racing a variant's first build leaves the variant served without its original

## Understanding

Planned against `origin/master` 6b657ae (includes #535 / PR #542). The issue's
line numbers predate #535; the code is now at:

- `Sources/CumulusCore/Storage/AttachmentStore.swift` `purge(_:)` (line 263)
  and `remove(_:)` (line 274): `FileManager.removeItem` on the key directory,
  a failure only logged.
- `Sources/CumulusCore/Storage/VariantBuilder.swift` `runChild` (line 266):
  the scratch file and log are made **in the key directory**, and
  `rename(scratch, destination)` is at line 293.
- `Sources/CumulusCore/Storage/AttachmentMiddleware.swift` line 61-65: a
  variant file on disk is served **before** the original is looked for.
- `Sources/CumulusCore/Storage/AttachmentBootHandler.swift` line 59-61 and
  `sweep` (line 144): the `serve`-only boot sweep, of `tmp/uploads/` only.

The fault as it is today: a purge and a first build of a variant can
interleave so that the key directory ends up holding a variant and no
original, and the middleware serves it. A deleted image stays public. Three
things let that happen, and the plan fixes each:

1. the middleware serves a variant without asking whether its original exists;
2. the builder creates files (scratch, log) in the directory the purge is
   emptying, so the purge's `rmdir` can fail and leave the directory for the
   rename to land in;
3. neither side looks again after it has written.

All the races, and what the design does with each (this is the reasoning the
implementer must keep in the code comments):

| Interleaving | Today | After this plan |
|---|---|---|
| purge finishes before the child starts (build was queued for a slot) | child runs, vips fails on the missing input, 500 page and an `error` log | no child is started; 404 |
| purge lists the directory before the scratch file exists | `rmdir` fails, variant renamed in, **served** | cannot happen: no scratch file is ever in the key directory |
| purge runs while the scratch file exists | scratch unlinked under vips, `emptyOutput`, 500 | scratch is elsewhere; the rename fails `ENOENT` (the directory is gone; `rename(2)` never creates a parent); 404 |
| the rename lands just before the purge lists the directory | purge removes it | same |
| the rename lands after the purge listed the directory | `rmdir` fails, variant stays, **served** | the builder's look after the rename sees no original, unlinks the variant and `rmdir`s the directory; 404 |
| purge unlinks the original after the builder's last look | n/a | then the purge's directory listing is later still, so it includes the variant and removes it (see "why this closes the TOCTOU") |
| a request arrives after purge while a variant file is still on disk | **served** | 404: the middleware requires the original |
| timeout memory / `inFlight` for a purged key | an entry can be remembered for 10 min | a build whose original is gone at its end is `originalRemoved`, never remembered; `inFlight` is cleared as always |

**Design chosen (both halves, as the issue allows; each gives one guarantee):**

- **Serving guarantee: the middleware.** A variant is served only when an
  original for its key is on disk. `purge` unlinks the original **first**. So
  from the moment a purge has unlinked the original, no request that starts
  afterwards is answered with the original or any variant, whatever is still
  on disk, whichever process built or purged it, and whatever a crash left.
  This half alone satisfies criterion 1. (A request already past its `stat`
  when the purge lands can still be answered with the file, or fail with a
  500 when Vapor's own `stat` or open finds the file gone; that is true of
  the original too, and #558 tracks it.)
- **Disk guarantee: the builder and the purge, by write-then-look.** The
  purge *unlinks the original, then lists the directory and removes what it
  lists*. The builder *renames the variant in, then looks for the original,
  and undoes the rename if it is gone*. Each side writes before it reads, so
  at least one of them sees the other's write:
  - if the purge's unlink is before the builder's look, the builder sees the
    original gone and removes the variant and the directory;
  - otherwise the unlink is after the look, which is after the rename, and
    the purge's listing is after its own unlink, so the listing includes the
    variant and the purge removes it.

  **Why this closes the TOCTOU.** A re-check before the rename alone leaves a
  window between check and rename. This design has no check-then-act step
  that matters: the pre-child check is only an optimisation, and the look
  that decides is *after* the rename. There is no lock, and it holds across
  processes (a job process purging while the server builds), because it
  relies only on the order of system calls within each side.

- **Scratch files move out of the key directory** to
  `<root>tmp/variants/<key>.<spec>.<16 hex>.<ext>` and `….log`. `<root>tmp/`
  is already on the root's filesystem by ADR 0069 decision 2 ("`tmp/` is on
  the same filesystem, so storing a spooled upload is a `rename`"), and it is
  already the child's `TMPDIR`. This is what removes the issue's named race
  (nothing appears in the key directory during a build except a finished
  variant, by one `rename`), and it makes the stale-file sweep one flat
  directory.
- **Stale scratch sweep: at boot, for `serve` only**, of `tmp/variants/`,
  beside the existing spool sweep and under the same rule (ADR 0082 decision
  11: Vapor boots before it dispatches a command, so only `serve` sweeps).
  It walks **one flat directory** whose size is the number of builds a crash
  interrupted, never the storage tree. It cannot delete a scratch file of a
  build in progress in this process: `didBoot` runs before the first request,
  and builds start only from requests. "Next build" was rejected: a file
  from a killed build is only seconds old when the server restarts and the
  browser asks again, so an age test would keep it, and without an age test a
  build would have to track live tokens and could still delete another
  process's file; and a variant nobody asks for again would keep its scratch
  for the life of the attachment. A boot sweep of the key directories was
  rejected: it walks every shard and key directory, one `readdir` per
  attachment, at every boot.

**Interpretation to confirm at the plan gate (flagged):** criterion 3 says
"stale `*.tmp.*` files left in key directories … are cleaned up". This plan
makes it impossible for a new build to leave one there, and sweeps where
they now live. It does **not** add a walk to remove `*.tmp.*` files that a
build killed under the #438/#535 code already left in a key directory. That
code merged on 2026-12-16, no app is deployed on it (#450, the first port
that registers variants, is still open), such a file is never served (the URL
parse refuses the name) and `purge` removes it with the directory. If the
owner wants the literal reading instead, the fallback is: keep scratch in the
key directory, and have each build unlink `*.tmp.*` names in its key
directory whose token is not in an actor-held set of live tokens. That
fallback keeps the "listed before the scratch existed" race alive on disk
(the builder then also has to `rmdir` after every build that finds its
original gone) and is not planned here.

## Milestone

M5 (docs/PRD.md §5). The Prose need is the "Attachments" row of
`docs/issues/m5/README.md`: `featured_image`, `avatar`, `default_og_image`
and `email_header_logo` with WebP variants, which Rails removes with
`purge_later` when the post, user or setting changes. Ports #447-#450 call
`req.attachments.purge(_:)` on delete and replace; a removed image must stop
being served. Found by the issue-reviewer on #532 (#438).

## ADR Coverage

**No new API surface.** `purge(_:)` keeps its signature; `VariantBuildError`
is internal; the settings seam is untouched; `FakeVips` is test support.

Internal behaviour that ADR 0084 describes does change, so ADR 0084 gets a
**dated amendment (2026-12-17, #536)**, in the form #535 used: one new
section at the end plus one-line `*Amended 2026-12-17 (#536): …*` pointer
notes under G5 and G7. No new ADR is needed (the next free number is 0087;
do not take it). ADR 0069 and ADR 0082 are not edited: nothing in them is
made false (0069 decision 2's table has no scratch row, and "purge is one
`rmdir -r`" still describes it).

The amendment records:

- the serving rule (a variant needs its original; `purge` removes the
  original first) and that it is the serving guarantee;
- the write-then-look protocol and the argument above, as the disk guarantee;
- G7: scratch and log are `tmp/variants/<key>.<spec>.<16 hex>.<ext>` and
  `.log`; swept at `serve` boot; why not the key directory, why not a walk;
- G5 gains a row: "the original was removed before or during the build" is
  a 404, no child memory, a `debug` log;
- residuals (see Risks): a child for a purged key runs to its end; two
  `serve` processes on one root; files left in key directories by earlier
  code; a separate mount for `tmp/`;
- "not measured: nothing was run against real vips for this amendment; the
  behaviour is the builder's own and is proven with the fake vips, on macOS
  and in `swift:6.2-noble`".

## Files to Touch

- `Sources/CumulusCore/Storage/DiskLayout.swift` — add
  `variantScratchDirectory` (`root + "tmp/variants/"`); `variantScratch` and
  `variantScratchLog` build `<dir><key>.<spec>.<token>.<ext>` / `.log` (the
  extension still last: it picks vips' saver); update the layout table in
  the type's doc comment.
- `Sources/CumulusCore/Storage/VariantBuildError.swift` — new case
  `originalRemoved` ("the original was removed before or during the build"),
  with its `description`; the type's doc comment gains "404 for
  `originalRemoved`".
- `Sources/CumulusCore/Storage/VariantBuilder.swift` — `runChild`: the
  pre-child look, the scratch directory, the look after the rename and its
  undo, `originalRemoved` whenever the original is gone at the end; `perform`
  needs no change (it remembers only `.timedOut`). Doc comments updated.
- `Sources/CumulusCore/Storage/AttachmentMiddleware.swift` — the variant arm
  finds the original before it serves an on-disk variant; `catch
  .originalRemoved` answers 404; the type's doc comment updated.
- `Sources/CumulusCore/Storage/AttachmentStore.swift` — public `purge`
  unlinks the originals first, then empties and removes the key directory by
  hand; the private purge keeps `remove(_:)`. Doc comment of `purge` gains
  one sentence on the order.
- `Sources/CumulusCore/Storage/AttachmentBootHandler.swift` — the `serve`
  sweep also sweeps `layout.variantScratchDirectory`; the warning text names
  the file without saying "upload spool" (nothing pins the text: only
  `AttachmentBootHandler.swift:150` holds it); doc comment updated.
- `Tests/CumulusCoreTests/VipsTestSupport.swift` — new `FakeVips.Mode.hold`,
  a `release()` helper, and a `scratchContents(_ root:)` helper.
- `Tests/CumulusCoreTests/VariantBuilderTests.swift` — the new race tests;
  the failure tests also assert the scratch directory is empty.
- `Tests/CumulusCoreTests/AttachmentServingTests.swift` — an on-disk variant
  without its original is a 404.
- `Tests/CumulusCoreTests/AttachmentStoreTests.swift` — purge removes the
  original and the variants even when the directory cannot be removed.
- `Tests/CumulusCoreTests/AttachmentBootTests.swift` — the scratch directory
  is swept for `serve` and not for other commands.
- `Tests/CumulusCoreTests/AttachmentKeyTests.swift` (where `DiskLayout`
  paths are pinned, line 65 area) — pin the two new paths.
- `Tests/CumulusCoreTests/VipsCommandTests.swift` — line 12's sample output
  path is a literal of the old shape; change it to the new shape so the
  sample is not misleading (the assertions do not depend on the shape).
- `docs/adr/0084-variant-builder-spellings-and-libvips-probe.md` — the
  amendment and two pointer notes.
- `docs/adr/README.md` — line 91, the 0084 index title: add "a variant needs
  its original, scratch under `tmp/variants/` (amended 2026-12-17)"; keep it
  one line.
- `.claude/skills/cumulus-conventions/SKILL.md` — the "Variants are built
  lazily" bullet (about line 1203) gains "a variant is never served without
  its original; purge during a build is a 404"; the "Files live under the
  root" bullet (about line 1220) names `tmp/variants/` and that both `tmp/`
  directories are swept at `serve` boot.
- `docs/issues/m5/README.md` — a new ticked line directly after #535's line
  (line 461): `- [x] #536 — Gap: a purge racing a variant's first build
  leaves the variant served without its original (found reviewing #532; ADR
  0084 amended 2026-12-17)`.
- `.claude/agent-memory/…` — untouched by the implementer unless its own
  agent memory applies; the directory is versioned on purpose, stage explicit
  paths only.

Not touched: `AttachmentVariantTests.swift` lines 112-113 (the URL parse
still refuses four-piece names; keep the pin), `VariantPipelineTests.swift`
line 117 (still true), `docs/demos/m5/image-variants/*` (point-in-time
transcripts; its A1 check counts `.tmp.` names in the key directory and
stays 0).

## Order of Operations

0. `git fetch && git rebase origin/master` on `issue-536-purge-race`; confirm
   `VariantBuilder.swift` still has `runChild` as described above.
1. **DiskLayout.** Add the scratch directory and re-point the two scratch
   path functions. Pin in `AttachmentKeyTests`: for root `/srv/storage/`,
   `variantScratchDirectory == "/srv/storage/tmp/variants/"`, the scratch
   path is `…/tmp/variants/<key>.<spec>.<token>.webp` and the log
   `…<token>.log`. Verify: `swift build`.
2. **Error case.** Add `VariantBuildError.originalRemoved`. Verify: build
   (the middleware's final `catch` still compiles; the switch in
   `description` is exhaustive).
3. **Builder (`runChild`).** In this order:
   1. resolve the executable as today;
   2. `guard AttachmentStore.isRegularFile(layout.publicOriginal(key, original))`
      else return `.failure(.originalRemoved)` (no child is spawned);
   3. `AttachmentStore.makeDirectories(layout.variantScratchDirectory)`; a
      failure is `.failure(.storeFailed(path:reason:))` (development and
      testing never ran the boot check that makes directories, so the
      builder makes it, every build: a handful of `mkdir` calls);
   4. run the child as today into the new scratch and log paths; read the
      log head; `unlink(log)`;
   5. on exit 0 with a regular, non-empty scratch: `chmod 0600`,
      `rename(scratch, destination)`. If the rename **succeeds**, look for
      the original again; if it is gone, `unlink(destination)`,
      `rmdir(layout.publicDirectory(for: key))` (ignore the result: it
      succeeds only when empty) and return `.failure(.originalRemoved)`;
      otherwise `.success`;
   6. every failure path (non-zero exit, signal, timeout, spawn failure,
      empty output, failed `chmod`/`rename`): `unlink(scratch)`, then if the
      original is gone return `.failure(.originalRemoved)` in place of the
      failure, else the failure as today.

   Keep steps 5's rename and look free of any `await`. Put the
   write-then-look argument in a comment at the look, and say there that
   moving the look before the rename reopens the race. Because
   `originalRemoved` replaces `.timedOut` when the original is gone,
   `perform` remembers no timeout for a purged key with no change.
   Verify: the existing `VariantBuilderTests` and `VariantPipelineTests`
   still pass (real vips is at `/opt/homebrew/bin/vips` on the development
   Mac, so the pipeline suite runs there).
4. **Middleware.** In the `.variant` arm, first find the original
   (`ImageType.allCases.first { isRegularFile(publicOriginal(key, $0)) }`);
   none is a 404. Then, as today: an on-disk variant is served (registered
   or not, unchanged); otherwise the registered-set and output-type guards,
   the development fallback and the build. Add `catch .originalRemoved`
   returning `Response(status: .notFound)` with a `debug` line ("… was not
   built: its original was removed"), before the general `catch`. A variant
   hit now costs up to four more `stat` calls; say so in the doc comment.
5. **Purge.** For the public overload only, replace `remove(directory)` with
   a private helper that:
   1. `unlink`s `layout.publicOriginal(key, type)` for **every**
      `ImageType.allCases` (not only `attachment.contentType`: a rebuilt
      `Attachment` may carry a wrong type, and the protocol needs the real
      original gone before the listing). `ENOENT` is not an error;
   2. lists the directory (`contentsOfDirectory`; a missing directory is
      nothing to do) and `unlink`s each name, ignoring `ENOENT`;
   3. `rmdir`s it; on `ENOTEMPTY` repeats 2-3 once (a variant renamed in
      during the pass; its builder also undoes it);
   4. logs the existing warning for any other failure, or if it is still
      not empty.

   Not `FileManager.removeItem`: what it does when an entry vanishes
   mid-walk is not something this design should depend on (the builder's
   undo can unlink a variant the purge has listed). Comment the order
   ("original first: the middleware's rule turns on it, and the builder's
   look after its rename relies on the listing being later").
6. **Boot sweep.** In `didBoot`, inside the existing `isServeCommand` branch,
   also `sweep(configuration.layout.variantScratchDirectory, …)`. Reword
   the warning to fit both directories.
7. **Fake vips: `Mode.hold`.** For a `thumbnail` run: copy the input to
   `"$D/held.$$"`, append the pid to `pids` (the line means "the input is
   held"), wait until `"$D/release"` exists (a `/bin/sleep 0.05` loop,
   bounded at 600 s like the other modes), then write the held copy to the
   output with mode 644 and exit 0. This stands in for real vips, which has
   the input open before a purge unlinks it. Do the copy after the script's
   `PATH=/usr/bin:/bin` line (the child's environment has no `PATH`) or use
   `/bin/cat`. Add `func release()` (creates `release`) and
   `scratchContents(_ root: String) -> [String]` (sorted names in
   `<root>tmp/variants/`, `[]` when the directory is missing).
8. **Tests** as in Test Strategy.
9. **Docs.** ADR 0084 amendment and pointer notes; `docs/adr/README.md`
   line; SKILL.md bullets; the ticked ledger line.
10. **Gates.** `bin/check` (state the result in the PR body). Then the
    targeted suites in a `swift:6.2-noble` container on its native
    filesystem (`git archive "$(git write-tree)"` into the container, not a
    bind mount):
    `swift test --filter "VariantBuilderTests|AttachmentServingTests|AttachmentStoreTests|AttachmentBootTests|AttachmentKeyTests|VipsCommandTests"`.
    On this machine heavy commands go through
    `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 536 <cmd>`.
    A Linux run that fails with `ETXTBSY` on the fake script is #531, not
    this change: re-run and say so.

## Test Strategy

Swift Testing, no Mongo, no real vips needed for any new test. Ordering is
proven by state (the fake's `pids` and `count` lines, the builder's `load`,
what is on disk), never by a wall-clock bound; child timeouts stay at the
30 s default except where a test needs the kill, and then at least 1 s as
#535's tests use. Every test that starts a held or hung child ends it in a
`defer` (`fake.release()` / `killHung(fake)`).

`VariantBuilderTests` (suite "Variant builder"), new cases:

- **"a purge during a build is a 404 and leaves nothing"** — `.hold`. Start
  the variant request in a `Task`; `waitForPids(fake, 1)`;
  `await app.cumulus.attachments.purge(image)`; expect the key directory
  gone; `fake.release()`; expect the request is `.notFound`; the key
  directory does not exist; `scratchContents(root) == []`; GET of the
  variant and of the original are both `.notFound`; `fake.lines("count")`
  has one line; `load == (0, 0, 0, 0)`. (Path: the rename fails `ENOENT`.)
- **"an original removed during a build: the variant is taken back out"** —
  `.hold`. As above, but instead of `purge` the test `unlink`s only
  `original.png`, leaving the directory. After `release()`: the request is
  `.notFound`, the key directory does not exist (the builder's `rmdir`),
  `scratchContents(root) == []`. This is the builder's half of the protocol
  (the purge listed the directory before the rename): the rename succeeds
  and the look after it undoes it. Mutant to check by hand once: delete the
  look after the rename; this test must fail with the variant on disk.
- **"a purge while a build waits for a slot starts no child"** —
  `.hangOn(specs: ["limit-w100-webp80"])`, `concurrency: 1`. Request `a`
  (hangs; `waitForPids(fake, 1)`), request `b` in a `Task`; wait until
  `builder.load.waiting == 1`; `purge(image)`; `killHung(fake)`. Expect both
  requests `.notFound` (`a`: its child was signalled and the original is
  gone, so not the 500 page), `fake.lines("count").count == 1` (no child for
  `b`), `load == (0, 0, 0, 0)`.
- **"a timed-out build of a purged image is not remembered"** —
  `.hangOn(specs: ["limit-w100-webp80"])`, `timeout: .seconds(1)` (the value
  `aTimedOutVariantIsNotRebuiltWithinThePeriod` uses). Call
  `builder.build` through the existing `outcome` helper in a `Task`;
  `waitForPids(fake, 1)`; `purge(image)`; expect the outcome is
  `.originalRemoved` and `load.rememberedTimeouts == 0`.
- **`failedBuildLeavesNoVariant`** (existing, three modes) and
  **`hungVipsIsKilled`** — add `#expect(scratchContents(root) == [])`.
  `concurrentVariantRequestsBuildOnce` likewise. Existing assertions on
  `keyDirectoryContents` stay as they are and still pass.

`AttachmentServingTests` (suite "Attachment serving"), new case:

- **"a variant on disk without its original is a 404"** — store, write
  `fill-96x96-webp80.webp` into the key directory by hand (as
  `unregisteredVariantIs404` does), GET is `.ok`; `unlink` the original;
  GET of the same URL is `.notFound`, and so is an unregistered-spec file
  written the same way. This is the serving guarantee, with no builder
  involved.

`AttachmentStoreTests` (suite "Attachment store"):

- **`purge`** (existing) — unchanged and must pass: the directory is gone,
  the shards stay, a second purge does nothing.
- new **"purge removes the original and the variants even when the
  directory cannot be removed"** — store; write a variant file by hand; make
  a subdirectory `stuck/` in the key directory (it cannot be `unlink`ed);
  purge; expect `original.png` and the variant gone, `stuck` still there,
  `await store.exists(stored) == false`. Also: purge an `Attachment` value
  whose `contentType` is changed to another type and expect the real
  original gone.

`AttachmentBootTests` (suite "Attachment boot"):

- extend **`spoolSweepOnlyForServe`** (or add a sibling with the same
  argument table): a file placed in `<root>tmp/variants/` before
  `asyncBoot()` is gone for `["App"]`, `["App", "serve"]`,
  `["App", "serve", "--port", "8081"]` and still there for
  `["App", "routes"]` and `["App", "db", "prepare"]`. Place both a
  `….webp` and a `….log` name. This is "stale scratch files are swept".

`AttachmentKeyTests`: the two new `DiskLayout` paths (step 1).

What is **not** pinned by a test, and why that is said out loud: the order
inside `purge` (original first) cannot be observed from outside without a
seam, and no seam is added for it. The store test above pins that the
original always goes; the comment in `purge` carries the argument. The
microsecond window itself (rename after the purge's listing) is exercised
through its two deterministic halves, the second and the serving test, not
by racing real threads.

Existing tests that change: only `VipsCommandTests` line 12's sample string
(cosmetic). No golden files. No generator change, so
`CUMULUS_GENERATOR_BUILD=1` is not needed.

## Non-Goals

- **No walk of `public/`** at boot or anywhere else, and no removal of
  `*.tmp.*` files that earlier code left in key directories (see the flagged
  interpretation). No orphan sweeper (ADR 0069 line 874 puts it out of
  scope).
- **Do not kill the child of a purged key**, and do not make `purge` wait
  for a build. The child runs to its end or its 30 s kill and holds one
  slot meanwhile; that is bounded and recorded as a residual.
- **Do not route `purge` through the builder actor** or add a lock. The
  protocol needs none, and an actor hop would not cover a purge from a job
  process.
- **No new settings field**, no age test on scratch files, no live-token set.
- **Do not change the private purge**, `store`, the spool, the slot queue,
  the timeout memory, or what an unregistered on-disk variant gets (still
  served, now only with its original).
- **Do not edit ADR 0069 or 0082**, and do not create ADR 0087.
- **Do not sweep `<root>tmp/` itself** (vips' own temporary files under its
  `TMPDIR`). If killed children are seen to leave files there, that is a
  follow-up issue.
- Do not re-run or edit the #438 probe transcripts.
- Do not add `tmp/variants/` to the production boot check's directory list:
  the builder makes it, and the writable probe already covers `tmp/`.

## Risks

- **A separate mount for `<root>tmp/`.** The rename from `tmp/variants/`
  to `public/…` needs one filesystem. ADR 0069 decision 2 already requires
  it for uploads (every `store` would fail first), so this adds no new
  requirement; a violation shows as `storeFailed` with `EXDEV` in the log.
  Name it in the amendment.
- **Two `serve` processes on one root.** A second server's boot sweep can
  delete the first one's live scratch file; that build fails once
  (`emptyOutput`, the 500 page) and the next request rebuilds. The spool
  sweep has the same property today. The serving guarantee is not affected.
- **`app.testing()` and the sweep.** The sweep runs in `didBoot`, which
  Vapor runs once per application; the builder tests call `app.testing()`
  repeatedly while a build is in flight. The new hold tests would fail (a
  swept scratch gives `emptyOutput`) if a second call booted again, so they
  double as the check.
- **`unlink` on a directory** is `EPERM` on macOS and `EISDIR` on Linux; the
  purge test with `stuck/` must not pin the error text, only what is left.
- **The fake's `hold` mode under load.** It records its pid only after the
  input copy, so `waitForPids` means "held". Keep the child timeout at 30 s
  in those tests so the builder never kills it first.
- **Middleware cost.** Up to four more `stat` calls per variant response.
  Not measured; they precede a file stream and are far below it. Do not add
  a cache.
- **A request in flight at the purge** (past its `stat`, before the stream
  opens) can still be answered with the file, or fail with a 500 when
  Vapor's own `stat` or open finds the file gone. The same is true of the
  original; #558 tracks it, out of scope here.
- **Review focus.** This is privacy-adjacent (a deleted image must stop
  being served). The reviewer should check the middleware rule and the
  purge order first: those two lines are the whole serving guarantee.

## Complexity Assessment

medium — about six small source edits and one new fake mode, no new API and
no migration, but the correctness argument is a concurrency protocol across
processes and it is privacy-adjacent, so it wants the careful (security)
review route even though the diff is small.

## Post-review amendment (2026-12-17)

The owner chose to fix two of the review's non-blocking findings
(PR #551, issuecomment-7808275144) before handoff. Nothing else changes.

1. **The test window.** In `aTimedOutBuildOfAPurgedImageIsNotRemembered`
   (`Tests/CumulusCoreTests/VariantBuilderTests.swift`), raise the child
   timeout from `.seconds(1)` to `.seconds(5)`. The purge must land before
   the child is killed; 1 s is too short when the test task is starved under
   load. The test now takes about 5 s. Change nothing else in the test.
2. **The 500 wording.** The ADR 0084 amendment of 2026-12-17 is on this
   branch and not yet merged, so edit it in place (no new dated amendment).
   Replace the sentence "A request already past its `stat` when the purge
   lands can still be answered, as for the original itself before this
   amendment." with wording that says such a request can still be answered
   with the file, or fail with a 500 when Vapor's own `stat` or open finds
   the file gone; that is true of the original too, and #558 tracks it.
   Make the same correction in this plan's two sentences on it (the serving
   guarantee and the "request in flight" risk).
3. **Ledger.** Add an unticked box for #558 under #557 in
   `docs/issues/m5/README.md`:
   `- [ ] #558 — Gap: a request racing a purge answers 500 instead of 404 (found reviewing #536)`

Non-goals: no code change for #558, and none for the review's nits.
