---
name: cumulus-scaffold-generator-probes
description: How PR #248 (issue #213, `cumulus g model|controller|scaffold`, ADR 0033) was reviewed — the odd-argument scratch-app loop, the five defects it found that the goldens and gated build cannot see, and the zsh `?` trap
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

Related: [[cumulus-auth-generator-probes]], [[cumulus-generator-probes]],
[[cumulus-review-workflow]].
