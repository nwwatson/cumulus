---
name: cumulus-scaffold-generator-probes
description: How PR #248 (issue #213, `cumulus g model|controller|scaffold`, ADR 0033/0034) was reviewed — the odd-argument scratch-app loop, the five r1 defects the goldens and gated build cannot see, the r2 batch recipe and the reserved-name gap it found, and the zsh `?` trap
metadata:
  type: project
---

PR #248 (#213, 2026-12-07): r1 one Blocking, five Should Fix. The goldens
and the gated nested build were green; every finding came from argument
sets they do not cover.

**Why:** emitters are functions from arguments to text, so a golden pins
one point. #218 (admin posts port) and any later `g job`/`g mailer`
emitter will have the same blind spot.

**What the odd-argument loop found (re-check on r2 and on later emitters):**

- **Swift refuses two files with one basename in a module.** `g scaffold
  Page --namespace admin` or `g controller Admin::Pages` in a fresh app
  writes `app/controllers/admin/PagesController.swift` next to `cumulus
  new`'s `app/controllers/PagesController.swift`: `error: filename
  "PagesController.swift" used twice`. prose-swift already has
  `app/controllers/PostsController.swift`, so ADR 0033's own #218 command
  hits it. Graded Blocking. Views with one basename are fine (the plugin
  names generated files by path).
- `SharedTemplateFiles.namespaceEnum` replaces `Admin` then `admin` in two
  passes: `--namespace superadmin` gives `enum Supersuperadmin {}`.
- A field named `draft` emits `draft = draft.draft` inside
  `apply(_ draft:)`.
- Model names are not checked: keywords (`Case` → `var case`), names equal
  to a generated test local (`Page`, `Form`, `Answer`, `Draft`,
  `Browser`), and Vapor exports (`Flag`, like the known `Session`
  ambiguity in [[cumulus-design-adr-review]]).
- `x:string?:unique` emits a plain unique index. After `db prepare` the
  second record with a blank value is refused ("has already been taken").
  The generated tests never see it: the test database has no indexes.

**How to apply (about 4 min cold, 10–20 s per rebuild):**

1. `$R/.build/debug/cumulus new $S/probe/hello --path $R`, then run each
   `cumulus g … --directory $S/probe/hello` with one suspect per scaffold.
2. **Quote every spec with `?` in zsh** (`'slug:string?'`); unquoted it
   dies with `no matches found` before cumulus runs.
3. Apply the printed lines with a python replace at the `Get("up", …)`
   anchor and the `app.cumulus.models = [Note.self]` line.
4. `swift build --build-tests`. Errors arrive one layer at a time
   (duplicate filename, then template errors, then App sources, then
   tests), so delete or hand-fix each offender and rebuild.
5. `CUMULUS_TEST_MONGO_URL=…/cumulus_review_N swift test --skip-build`.
6. For index behaviour run `MONGO_URL=<same db> swift run --skip-build App
   db prepare` first, then a `ZZProbeTests.swift` in `Tests/AppTests`.
7. `swift format lint --strict --configuration .swift-format --recursive
   app Tests`, then drop the database with mongosh.

Sets that passed and need no re-probe: `--namespace super_admin`,
acronym model `APIKey`, `g controller Reports show` (member-only
`Resources`), first field `bool`, `references?:index`,
`references:unique`, a model with no fields.

**r2 (1ed2ff0, no Blocking, one Should Fix):** all r1 items fixed (ADR
0034: `admin/AdminPostsController.swift`, writer basename refusal, sparse
unique index, `self.` in `apply`, refused names, `App.<Type>` + `record`
in generated tests).

- **Batch the names.** 34 scaffolds in one fresh app, one build (~3 min),
  390 tests in under a second. A model that shadows a framework type fails
  first in the app's *own* files, so remove that scaffold and rebuild.
- **The gap found:** `reservedTypes` covers what the emitters spell, not
  what `cumulus new` / `g auth` files spell. `Response` breaks
  `HealthController.swift`, `Environment` breaks `Entrypoint.swift`
  (both observed); `Root`, `Resource`, `Abort` by reading. Re-check on any
  later emitter: grep capitalized identifiers in `AppTemplate` and
  `AuthTemplate` against the list.
- A model named `Error` builds but shadows `Swift.Error` in tests too:
  write `any Swift.Error` in a probe test.
- Sparse proof: `MONGO_URL=<db> swift run --skip-build App db prepare`
  prints `unique sparse`; then two nil records, two blank form posts (blank
  decodes to nil), and a duplicate non-nil value that must still fail.
- #218 dry run: `cp -R app Tests Package.swift` from prose-swift into the
  scratchpad, run the ADR's command with `--skip`, then
  `find app -name '*.swift' | awk -F/ '{print $NF}' | sort | uniq -d`.
- Filter build logs with `grep -E '^[^ ].*\.swift:[0-9]+:[0-9]+: error'`;
  a bare `grep error` prints the whole swift-frontend command line.
- The built `cumulus` keeps an old mtime after a relink; check behaviour,
  not the timestamp.

Related: [[cumulus-auth-generator-probes]], [[cumulus-generator-probes]],
[[cumulus-review-workflow]].

**PR #273 (#253, ADR 0036, `as String` on `string`/`text` controls,
2026-12-08): no Blocking.**

- Cheapest independent proof of a "must fail to compile" generator AC: fresh
  `cumulus new`, hand-write the differing model, `g scaffold … --skip`,
  plain `swift build` (no `--build-tests`), strip ANSI, `grep ': error: '`.
  One cold build (~4 min). Make every spec'd field differ (here `string`,
  `string?`, `text`, `text?` all `SafeHTML`) so the probe covers what the
  committed must-fail phase leaves out (it used `title: String`).
- Error waves are not fixed: the raw `--skip` result printed only the four
  view errors, no `Draft` errors, although the planner saw them together.
- Then apply the fix the ADR names (`.value`) and rebuild: exit 0 proves the
  documented remedy.
- The implementer's mutant logs sit in the session scratchpad
  (`mutant*.log`, `gated*.log`); read them before re-running a 5-minute
  gated test to check a "mutant killed" claim.
- Golden check for an added-token change: `sed -E` the token out of the new
  file and `diff` against `git show origin/master:<file>`.
- Recurred: planner memory left unstaged; Linux run of the new gated phase
  not done (it matches build output by line prefix).

**PR #282 (#268, `g scaffold` prints `AuthGenerator.secretHint`,
2026-12-08): no Blocking.**

- The scaffold `stdout.txt` goldens are built from `steps()` on the stock
  `configure.swift`, never from `run()`. The 20-second proof of the wiring
  is the built binary: `cumulus new`, `g scaffold` (five steps), python
  splice of the secrets call at the `routes(Routes.self)` anchor,
  `g scaffold` again (three steps), and `g auth` in a copy of the app with
  a regex compare of the "Outside development … makes one." block.
- The `configured` scan only knows `//` at line start. A one-line
  `/* try app.cumulus.secrets.configure() */` or a trailing `// …` mention
  counts as configured and now hides both steps (probed, pre-existing).
- A PR-body "possible follow-up" can be false: #282 said `g controller`
  generates non-GET actions; `GenerateController.writeActions` refuses
  `create`/`update`/`destroy`. Read the named generator before asking for
  the follow-up to be filed.
- `secretHint` continuation lines sit at column 0 under a numbered step,
  while the scaffold's own steps indent by three. Same in `g auth`; a nit.
