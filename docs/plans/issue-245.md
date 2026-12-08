# Issue #245: Gap: `cumulus g auth` refuses in an app that already has app/models/Current.swift

Planned 2026-12-08 against `origin/master` 124e34b, on Swift 6.4.2 (macOS) and
6.2.4 (`swift:6.2-noble`). Every "probed" below was run in this session.

## Understanding

`cumulus g auth` copies `Sources/cumulus/AuthTemplate/**` into an app through
`GeneratedFileWriter`. One of those files is `app/models/Current.swift`, an
`enum Current` with `session` and `user`. The conventions skill teaches that
same file name for any request context, so an app that already has a `Current`
(prose-swift: `site`, `navigation`, `baseURL`) gets
`these files already exist …: app/models/Current.swift` and exit 1, and
`--force` would replace its `Current`.

The fix is the one ADR 0035 describes:

1. The auth statics move to a new template file,
   `app/models/Current+Authentication.swift`, as `extension Current { … }`.
2. `app/models/Current.swift` shrinks to `enum Current {}` plus its doc comment,
   and is marked **create if missing**: created when absent, `identical` when
   the bytes match, and otherwise `skip` under every policy, `--force`
   included. It never counts as a conflict and never triggers ADR 0034's
   basename refusal.

Nothing else about `g auth` changes: the other 16 files keep the shared
create / identical / skip / force policy, and the printed steps are untouched.

### What the probes showed

- **The design compiles.** A `cumulus new` app with its own
  `enum Current { static let site = RequestLocal<String>() }` plus the planned
  extension file built with `swift build --build-tests` (91 s, macOS). A
  stand-in with the same shape typechecks under `-swift-version 6
  -warnings-as-errors` on 6.4.2 and 6.2.4, for `enum`, `struct` and
  `final class`.
- `enum Current {}` and the extension file pass
  `swift format lint --strict` with the repo's `.swift-format`.
- **Sort order.** `"app/models/Current+Authentication.swift"` sorts before
  `"app/models/Current.swift"` (`+` is 0x2B, `.` is 0x2E), so the generator
  prints the extension line first.

### Flaws found in ADR 0035 (plan follows the ADR as written; the user decides)

1. **An app that already ran `g auth` breaks on its next run, and the error
   points somewhere else.** Such an app (prose-swift after 7368fdc, and every
   app generated before this change) has `session` and `user` inside its
   `Current.swift`. After this change a re-run prints `skip` for that file and
   `create` for `Current+Authentication.swift`, and the app stops building.
   ADR decision 1 says the compiler reports "a redeclaration, at the line".
   Probed in a real app build: the first and only error is
   `ambiguous use of 'user'` at `app/controllers/admin/DashboardController.swift:10`,
   a use site, with no mention of either `Current` file. (A single-module
   `swiftc -typecheck` does say `invalid redeclaration of 'user'`, at the
   extension file's line; `swift build` does not get that far.) The remedy is
   to delete the two statics from the app's `Current.swift`. Deleting the new
   file does not work, because the next run creates it again. The ADR does not
   name this case or the remedy. Suggested amendment before acceptance: say so
   in decision 1, and consider a printed step, shown only when `Current.swift`
   was skipped, that names the remedy. **This plan does not add that printed
   step**: it is outside the ADR, and it would edit `AuthGenerator.instructions`,
   which #246 is changing in parallel. The plan does document the remedy in the
   conventions skill (step 7).
2. **The ADR's sample transcript has the two lines in the wrong order.** It
   shows `skip app/models/Current.swift` above
   `create app/models/Current+Authentication.swift`. The real order is the
   reverse (see Sort order). Cosmetic; tests pin the real order.
3. **The table does not say what wins when the target exists and a twin
   exists elsewhere.** This plan uses: look at the target first (`identical`
   or `skip`); only an absent target with a twin elsewhere reaches row 4
   (`skip`). Both orders give `skip` or `identical`, never a write, so the
   choice affects only the printed word.
4. **The ADR's header says "Status: accepted"** while the file is uncommitted
   and the caller describes it as a draft. Acceptance is the user's call at
   the gate (acceptance criterion 1).

The ADR's other compile-error claim holds: an app whose `Current` lives in a
file with another name gets `invalid redeclaration of 'Current'` in both
files (probed in a real app build).

## Milestone

M2 (admin and writes). The Prose need is #216, the admin-auth port: `g auth`
refused in prose-swift because of its M1 `Current`, and the port merged two
enums by hand (prose-swift 7368fdc). The ledger lists #245 under #216 in
`docs/issues/m2/README.md`.

## ADR Coverage

ADR 0035 (`docs/adr/0035-g-auth-extends-an-existing-current.md`), which amends
ADR 0029 decision 5 and builds on ADR 0033 decision 2 and ADR 0034 decision 1.
It is uncommitted and not yet accepted by the user; implementation must not
start until it is (step 0). There is no new framework API: the change is in
what the CLI writes and in one internal CLI type (`GeneratedFile`).

## Files to Touch

- `docs/adr/0035-g-auth-extends-an-existing-current.md` — commit it as the user
  accepted it (it is untracked today). The implementer does not edit its text.
- `docs/adr/README.md` — add the 0035 line to the index, after 0034.
- `Sources/cumulus/AuthTemplate/app/models/Current.swift` — reduce to
  `import CumulusCore`, the doc comment and `enum Current {}`, with the exact
  bytes of the ADR's first sample (minus its `// app/models/…` caption line).
- `Sources/cumulus/AuthTemplate/app/models/Current+Authentication.swift` — new:
  `import CumulusCore` and `extension Current` holding `session` and `user`
  with their two doc comments unchanged. The type-level doc comment is the
  ADR's first sentence followed by the second paragraph of today's
  `Current.swift` comment, moved verbatim ("`RequireAuthentication` sets
  both, … never read them.").
- `Sources/cumulus/GeneratedFile.swift` — `GeneratedFile` gains
  `createIfMissing: Bool` (default `false` on both inits);
  `GeneratedFileWriter.write` classifies such a file per ADR 0035 decision 2;
  the basename check exempts it from a twin that is present on disk; doc
  comments on `write`, `Outcome.Action.skip`, `Outcome.line` and `WritePolicy`
  say so.
- `Sources/cumulus/AppGenerator.swift` — doc comments only, on
  `GeneratorError.filesExist` and `.basenameTaken`: neither is thrown for a
  create-if-missing file. No behaviour change.
- `Sources/cumulus/AuthGenerator.swift` — a static set of create-if-missing
  paths (`app/models/Current.swift` only); `generate(policy:from:)` marks
  those files; the type's doc comment names the exception. Do not touch
  `instructions`, `secretHint` or any snippet (#246 owns them).
- `Sources/cumulus/GenerateAuth.swift` — doc comment names the exception, and
  a one-sentence `discussion:` on the command so `cumulus g auth --help` says
  that `app/models/Current.swift` is kept when it exists, `--force` included.
  (This sentence is not in the ADR's "What changes"; it is help text for the
  ADR's behaviour. Strike it if the user wants the ADR's list exactly.)
- `Tests/CumulusCLITests/GeneratedFileWriterTests.swift` — new cases for
  create-if-missing (see Test Strategy).
- `Tests/CumulusCLITests/GenerateAuthCommandTests.swift` — file list gains the
  new path (17 entries, "ten Swift app files"); new tests for an app with its
  own `Current.swift`; the gated build test gains a second phase.
- `.claude/skills/cumulus-conventions/SKILL.md` — the `g auth` section (around
  line 555): add `Current+Authentication.swift` to what is copied, say that
  `Current.swift` is created only when missing and never overwritten, and give
  the two remedies (statics already in the app's `Current`: delete them there;
  `Current` declared in another file: delete the generated `Current.swift`).
- `docs/issues/m2/README.md` — tick #245 (line 126).
- `.claude/agent-memory/issue-planner/` — the planner's memory files that came
  with this plan; stage them with the plan.

Not touched: `Tests/CumulusCLITests/NewCommandTests.swift` (its disjointness
check reads `generatedAuthFiles`), `GeneratorNamesTests.swift`
(`everyTemplateTypeIsReserved` takes declarations as a union across files, so
`Current` stays declared and `Session`, `User`, `RequestLocal` stay covered),
`Package.swift` (`.copy("AuthTemplate")` copies the tree).

## Order of Operations

0. Confirm with the user that ADR 0035 is accepted, and whether flaws 1 to 4
   above changed its text. If decision 2's table or the file names changed,
   stop and re-plan. Fetch and rebase on `origin/master`; if #246 has merged,
   keep its edits to `AuthGenerator.instructions`, `User.swift` and the
   template tests as they are.
1. `GeneratedFile.createIfMissing`: add the stored property and the defaulted
   init parameters. `swift build`; all 19 existing `GeneratedFile(` call sites
   compile unchanged.
2. `GeneratedFileWriter.write`, with the writer tests from Test Strategy
   written first and failing:
   - Basename check: a create-if-missing file is exempt when its twin is a
     file **present on disk** at another path. Two **planned** files with one
     basename stay refused even when one is marked (that is a generator bug,
     not an app state).
   - Classification of a marked file: target present with the same bytes is
     `identical`; target present with other bytes is `skip`; target absent
     with a twin elsewhere under `app/` is `skip`; otherwise `create`.
   - The `.refuse` conflict list must not include a marked file. Today the
     list is derived from the `skip`/`force` actions, so the writer has to
     track conflicts separately from actions.
   - A marked file is never in the write loop unless its action is `create`.
   - `pathBlocked` is unchanged and still applies to a marked file.
3. `AuthGenerator`: mark `app/models/Current.swift`. Add the command-level
   tests from Test Strategy.
4. Template: reduce `Current.swift`, add `Current+Authentication.swift`.
   Update `generatedAuthFiles` and its header comment.
   `swift test --filter CumulusCLITests` passes (`templateMatchesTheFileList`,
   `writesEveryFileIntoAnApp`, `everyTemplateTypeIsReserved`).
5. `GenerateAuth`: doc comment and `discussion:`; update the doc comments in
   `AuthGenerator.swift`, `GeneratedFile.swift` and `AppGenerator.swift`.
6. Extend the gated build test (Test Strategy, phase 2) and run
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.
7. Conventions skill, ADR index line, ledger tick.
8. `bin/check`. Then a Linux probe, since CI is off: `git archive` the branch
   into a `swift:6.2-noble` container on its native filesystem and run
   `swift test --filter CumulusCLITests` there (the new file name has a `+`,
   and the template is a copied resource). State both results in the PR body.
9. Commit with explicit paths (never `git add -A`): the ADR, the files above,
   this plan and the planner memory. The subject is imperative and the body
   names M2.

## Test Strategy

Swift Testing throughout; no MongoDB is needed except for the nested app's own
tests in the gated build, which already skip when the server is absent.

**`GeneratedFileWriterTests` ("Generated file writer"), new cases, each over
`policies` (`.refuse`, `.skip`, `.force`) unless noted:**

- *a create-if-missing file that is absent is created* — bytes written,
  action `create`.
- *a create-if-missing file with the same bytes is identical*.
- *a create-if-missing file with other bytes is kept and is not a conflict* —
  planted bytes unchanged, action `skip`, line `skip    <path>`, no throw
  under `.refuse`, not replaced under `.force`, and a second unmarked file in
  the same run is created.
- *a real conflict beside a kept create-if-missing file still refuses*
  (`.refuse` only) — a marked file and an unmarked file both planted with
  other bytes; `GeneratorError.filesExist` names **only** the unmarked path,
  and the tree is unchanged. Under `.force` in the same setup the unmarked
  file is `force` and the marked one stays `skip` with its bytes.
- *a create-if-missing file whose basename is elsewhere under app/ is
  skipped, not refused* — plant `app/lib/Current.swift`, plan a marked
  `app/models/Current.swift`: no `basenameTaken`, action `skip`, nothing
  exists at the target, a second planned file is created.
- *two planned files with one basename are refused even when one is
  create-if-missing*.
- Controls already in the suite and left unchanged: `otherBytesRefuse`,
  `otherBytesForce`, `basenameTakenByAnAppFile`. They show the same inputs
  without the mark still refuse or overwrite.

Each new case kills one mutant; the implementer should confirm by reverting
the matching line: mark ignored in classification (kept-file case fails under
`.refuse` and `.force`), mark ignored in the conflict list (kept-file case
throws), mark ignored in the basename check (twin case throws), twin case
classified `create` (a file appears at the target).

**`GenerateAuthCommandTests` ("cumulus g auth"):**

- `generatedAuthFiles` gains `app/models/Current+Authentication.swift`.
  `templateMatchesTheFileList` then proves the template and the list agree.
- New, over `[[], ["--skip"], ["--force"]]`: *keeps an app's own
  Current.swift and writes every other file*. In `GeneratorTestSupport.withApp`,
  plant `app/models/Current.swift` with app bytes, run
  `GeneratorTestSupport.runCommand(["g", "auth", app.path] + flags)` and
  expect no throw (that is the exit-0 path). Then: the planted bytes are
  unchanged; every other path in `generatedAuthFiles` equals its template
  bytes; `AuthGenerator.generate` under the same policy returns `skip` for
  `Current.swift` and `identical` for the rest; in the sorted outcomes
  `Current+Authentication.swift` comes immediately before `Current.swift`.
- New: *`--force` over an edited app still keeps Current.swift* — after a
  first run, edit both `User.swift` and `Current.swift`; `--force` returns
  `force` for `User.swift` and `skip` for `Current.swift`, bytes kept.
- New: *an app with Current.swift elsewhere under app/ is not refused* —
  plant `app/lib/Current.swift`; the run succeeds and
  `app/models/Current.swift` does not exist.
- New: *`g auth --help` says Current.swift is kept* — the help text from
  `CumulusCLI.helpMessage(for: GenerateAuth.self)` contains
  `app/models/Current.swift`.
- Existing tests that keep passing unchanged, and why that is not luck:
  `writesEveryFileIntoAnApp` (fresh app: all `create`, bytes equal the
  template, now 17 files), `rerunIsIdenticalAndAnEditIsRefused` (edits
  `User.swift`, which is not marked; its `identical` count reads
  `generatedAuthFiles.count`), `refusesExistingFilesAndWritesNothing` and
  `forceOverwritesAndPrintsForce` (they plant `Planted.swift`, not marked).

**Gated generate-then-build (`generatedAuthBuildsAndItsTestsPass`,
`CUMULUS_GENERATOR_BUILD=1`):**

- Phase 1 is today's test, unchanged: fresh app, `g auth`, printed lines
  applied, lint, `swift build --build-tests`, an identical re-run, and the
  app's tests when MongoDB answers. It now proves the generated empty
  `Current` plus the extension compile and that `Current.session` and
  `Current.user` are read (by `Authentication.swift` and
  `DashboardController.swift`).
- Phase 2, added after phase 1 in the same app so the cold build is paid
  once: overwrite `app/models/Current.swift` with an `enum Current` that has a
  static of its own (`static let site = RequestLocal<String>()`), and plant
  one small app file that reads `Current.site`, `Current.session` and
  `Current.user` in one function. Run the generator under `.refuse` and then
  `.force`: `Current.swift` is `skip` both times, its bytes are kept, every
  other file is `identical`. Run `swift build --build-tests` again (it is
  incremental) and expect status 0. That is acceptance criterion 5. Keep the
  planted files lint-clean, and run the lint before phase 2 as today.
- The database name stays `cumulus_generated_212`.

No golden file changes: `g auth` has none (the template tree is the golden,
checked byte for byte by `writesEveryFileIntoAnApp`). The one existing pin
that changes is the file list, and it changes because the generator now
writes 17 files, which is the feature.

## Non-Goals

- No printed "merge" or "remove these statics" step, and no edit to
  `AuthGenerator.instructions` or `secretHint` (flaw 1 is for the ADR; #246
  owns those strings).
- No edits to `AuthTemplate`'s `User.swift`, `Tests/AppTests/AuthTests.swift`
  or `AuthFormTests.swift`, the AppTemplate's `compose.yaml`, `.env.example`
  or `README.md`. Other sessions own them.
- No parsing or rewriting of the app's `Current.swift`, and no detection of
  `session`/`user` inside it (ADR 0035, Rejected).
- No new flag, and no change to `WriteOptions` or its shared help strings.
- No create-if-missing mark on any other file, in `g auth` or in
  `g model|controller|scaffold`. `ModelEmitter`, `ControllerEmitter` and
  `ScaffoldEmitter` are untouched.
- No change to `GeneratorError` cases or messages.
- No change to prose-swift. Splitting its merged `Current` into the two files
  is port work for a later `g auth` run there, not this issue.
- No edit to ADR 0029, 0033 or 0034 (accepted records are not edited; 0035
  amends them).
- No new `Outcome.Action` case such as `keep`: the ADR says the word is
  `skip`.

## Risks

- **Upgrade path (flaw 1).** After this merges, any app that already ran
  `g auth` and runs it again gets a broken build with an error at a use site.
  prose-swift is such an app. The skill text in step 7 is the only place the
  remedy is written unless the ADR is amended.
- **Merge order with #246.** Both issues edit
  `Tests/CumulusCLITests/GenerateAuthCommandTests.swift` and
  `Sources/cumulus/AuthGenerator.swift`, in different declarations. Whoever
  lands second rebases; this plan's edits stay out of `instructions`,
  `printsTheLinesToAdd` and the template test files to keep that mechanical.
- **`skip` for a file that does not exist** (the twin row) prints
  `skip    app/models/Current.swift` with nothing at that path. That is the
  ADR's table; an app in that state then fails to build with
  "cannot find type 'Current'" unless the twin declares it.
- **The conflict list is derived from actions today.** A minimal edit that
  only changes the classification would make a kept `Current.swift` refuse
  the run under the default policy. The "is not a conflict" test under
  `.refuse` is the pin.
- **Gated test time.** Phase 2 adds two generator runs and an incremental
  build to a test that takes about four minutes.
- **Linux.** The static-in-extension shape was probed on 6.2.4 with a
  stand-in type, not with the real `RequestLocal` in a container build. Step 8
  covers the CLI tests there; the nested app build on Linux is not part of the
  gate today.

## Complexity Assessment

medium — the template split is two small files, but the writer gains a third
classification path that must stay out of both refusals under three policies,
and it is shared by every generator.

## Amendment (orchestrator, after planning)

ADR 0035 has been revised in response to the flaws listed above, and is still awaiting the user's acceptance:
- Flaw 1: new decision 3. When `app/models/Current.swift` comes out `skip`, `AuthGenerator`'s printed steps add one telling the user to delete any `session`/`user` their `Current` already declares. This is in scope for #245. It edits `instructions(...)`, so whichever of #245 and #246 lands second rebases that hunk. Add a command test: the step is printed on `skip` and absent on `create`.
- Flaws 2–4: the transcript order is fixed, "target checked first" is stated, and the status is now "proposed" (it becomes "accepted" when the user accepts it at this gate).

## Amendment 2 (review of PR #264, approved by the user 2026-12-08)

The review (posted on #264) found two Should Fix items. Both are fixed in this PR, not filed as follow-ups.

### R1. The kept step names the file that was kept

When `app/models/Current.swift` comes out `skip` because a `Current.swift` twin exists elsewhere under `app/` (e.g. `app/lib/Current.swift`), the step must name the twin's path, not `app/models/Current.swift`, which does not exist.

- Replace `keptCurrent(in:) -> Bool` with a function that returns the kept file's app-relative path, or nil:
  - `app/models/Current.swift` when that file exists in the app;
  - otherwise the `Current.swift` found under `app/`, using the same normalization and sort as the writer's basename scan (the first in sorted order).
  - It needs the app URL, so make it an instance method on `AuthGenerator` or pass `app`.
- `keptCurrentStep` becomes a function of that path: `"In <path> (kept), delete any `session` or `user` your Current already declares: Current+Authentication.swift declares them now."`
- When the path is `app/models/Current.swift`, the text must be byte-identical to today's, as ADR 0035 decision 3 quotes it. Decision 3 is otherwise unchanged; it simply names the kept file. Do not edit the ADR.

### R2. A test pins that `g auth` prints the step

Move what `GenerateAuth.run` prints into one function that returns the text: `AuthGenerator.report(outcomes:manifest:app:)`, or similar, built on the existing pieces (status lines, then `instructions`). `run` prints its result. Then add command tests:
- an app with its own `app/models/Current.swift`: the full report contains the step naming `app/models/Current.swift`, as step 1;
- an app with `app/lib/Current.swift`: the report names `app/lib/Current.swift` and does not contain `In app/models/Current.swift`;
- a fresh app: no kept step.

Mutant check: passing nil/false for the kept path in `run`'s composition must fail a test.

### Nit (also in scope)

The `--help` test asserts only that the path appears; also assert the help includes "kept" and "--force".
