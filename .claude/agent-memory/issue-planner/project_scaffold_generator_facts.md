---
name: cumulus-scaffold-generator-facts
description: Facts probed while planning #213 (`cumulus g model|controller|scaffold`, ADR 0033) — ADR sample code is not compiled (a Resources argument-order error was found by building it), what a full CRUD scaffold needs from the framework and that it all exists, the CLI target's no-Vapor constraint on sharing inflection rules, lint behaviour on string literals and golden files under Tests, and the scratch-app plus container probe recipe with timings
metadata:
  type: project
---

Planned 2026-12-07 against master 8aed593. Probed on Swift 6.4.2 (macOS) and 6.2.4
(`swift:6.2-noble`, native filesystem). Re-check before citing.

- **An accepted ADR's Swift samples are not compiled.** ADR 0033's routes sample wrote
  `Resources(in:, index:, show:, new:, create:, …)`; swiftc answers
  `argument 'new' must precede argument 'show'`. `Resources.init` order is
  `in, param, index, new, create, show, edit, update, destroy`. Build the ADR's sample output
  in a scratch app before planning around it, and report mismatches as plan notes (the fix to
  an accepted ADR is an `extends` record, see [[adr-nits-declined]]).
- **A CRUD scaffold needs no new framework API** (all probed in a generated app):
  `Resources` with an `ObjectID` param (`P` inferred from the actions; a non-hex id is a 404;
  the route table prints the param as `ObjectId`), `Routes.x.path(model.id)` /
  `editPath` / `newPath` inside templates, `.hexString` in templates without importing BSON,
  `{ value }` for `Int`/`Double`/optionals (nil → `value=""`, Double 0 → `0.0`),
  `@if let notice = context.flash.notice { … }`, `@template()` with no props (macOS only),
  `req.form` decoding `Int`/`Double`/`Bool`/`Date`/`ObjectID` and optionals, and the
  round trip `apply(decode(render(filled))) == filled` for all of them.
- **`-> some AsyncResponseEncodable` actions passed to `Resources` build on 6.2.4 in debug**
  when the routes are in their own file (the `g auth` shape). See
  [[cumulus-swift62-existential-hang]] for when it hangs.
- **`cumulus-cli` links no Vapor on purpose** (`Package.swift` comment: CumulusAssets +
  ArgumentParser only). So the CLI cannot import `Inflector.pluralize` / `String.underscored`
  (CumulusCore) or `ValidationErrors.humanized` (CumulusData, internal). A generator that
  needs those rules keeps its own copy; a test target may depend on CumulusCore and
  CumulusTemplates (`TemplateTypeName.derive(fromViewPath:)`) to pin agreement.
- **A checkbox cannot carry `Bool?`**: unchecked is absent, which decodes as `nil`, so a
  stored `false` becomes `nil` on save. Refuse or avoid optional booleans in generated forms.
- **`swift format lint` does not flag long lines inside a multi-line string literal**
  (probed with the repo's `.swift-format`, 110 columns), so emitter source may hold long
  literal lines. Generated `.swift` output is still linted in the nested app.
- **Files under `Tests/**` are linted by `bin/check`** (`--recursive Sources Tests Plugins`),
  so golden `.swift` files there get a format check for free, but need an `exclude:` on the
  test target or they compile into it.
- **`RouteEntry` has only the internal memberwise init**; `RouteTableCommandTests.entry` and
  `Cumulus+Routes.swift` are its two callers. `FixtureAppTests` pins the fixture table field
  by field.
- **Shared-writer semantics change `g auth`:** under create/identical/skip/force a re-run over
  unchanged files is all `identical` and exits 0, so tests that pinned "a re-run refuses"
  must edit a file first.
- **Probe recipe and timings:** `.build/debug/cumulus new <scratch>/probe --path <worktree>`,
  `g auth`, hand-write the planned output, apply the printed lines; cold `swift build`
  1m50s on macOS, `swift test` seconds after. For Linux: `git archive HEAD` of the worktree
  to `cumulus/`, the app beside it with its dependency path rewritten to `../cumulus`, piped
  by `tar` into a named container; `swift build --build-tests` took 191 s, and the app's
  tests reached the host's Mongo at `mongodb://host.docker.internal:27017/<db>`. Filter
  build output through `grep -E "error|warning: |Build complete"`: a failed frontend command
  line is tens of kilobytes. Drop the probe database afterwards.
- **Review of PR #248 (same day) found what the plan missed — check these for any generator:**
  Swift refuses two files with one basename in a module, so a generated path must be unique by
  *basename* across `app/`, not just by path (`admin/PostsController.swift` vs a top-level one;
  prose-swift and `cumulus new` both have top-level controllers). A model name is also a
  variable name, a test local and a type that may shadow or be ambiguous (`Case`, `Form`,
  `Flag`): enumerate keyword, local and imported-name clashes; tests qualify as `App.<Type>`
  (the `App.Session` precedent). A field can equal a parameter name (`draft`). Chained
  `replacingOccurrences` re-matches inserted text (`superadmin`). The generated app's test
  database has no indexes, so index faults (plain unique on an optional field) only show after
  `db prepare`. zsh globs an unquoted `?`. Plan odd argument sets, not only the ADR's samples.
  ADR 0034 amends 0033 for the file name and the sparse index.

- **Template-declared types are covered by the existing-file rule only when each has its own
  file** (#249): the writer compares paths and basenames, never declared types, so a second
  type in a template file (`Author` inside `Note.swift`) let `g scaffold Author` exit 0 into a
  redeclaration. Keep `cumulus new` / `g auth` templates one type per file named after the
  type. `everyTemplateTypeIsReserved` subtracts a cross-file union of declarations, so moving
  a type between template files never trips it. Fresh-app refusal tests need no planting:
  `GeneratorTestSupport.withApp` + `runCommand` + `snapshot`. `NewCommandTests.generatedTree`
  is the only hand-kept list of template files (the generator walks the tree).

**Why:** #213 is the first generator whose output depends on its arguments; these decided
what the plan could promise and where ADR 0033's samples needed correcting.

**How to apply:** cite for #218 (port runs the scaffold), M3's `g job`/`g mailer`, any later
generator or emitter work, and any plan that leans on an ADR's sample code. Related:
[[cumulus-auth-generator-facts]], [[cumulus-form-test-helper-facts]],
[[cumulus-routes-dsl-facts]], [[cumulus-swiftpm-consumer-facts]].

**Generated-template facts probed 2026-12-08 (#253, master 276ca2f; 6.4 macOS, wording also 6.2.4):**
- The template compiler passes any Swift expression through, so `{ x as String }` /
  `{ x as String? }` become `buffer.text(x as String)`; a same-type `as` is no warning, even
  under `-warnings-as-errors`. A `SafeHTML` there fails with `cannot convert value of type
  'SafeHTML' to type 'String' in coercion` (identical on both toolchains).
- **`SafeHTML` is written raw in a quoted attribute value too**, not only in `<textarea>`:
  every `{ }` is `buffer.text`, and the `SafeHTML` overload wins. Framework-level refusal is
  undesigned (would need `/design-api`).
- A template diagnostic's header is `<dotted view path>.html:<template line>:<generated
  column>`; the expression is only in the snippet, which is the generated Swift line.
- **macOS `swift build` output is ANSI-coloured even through a pipe, with a code inside the
  snippet's highlighted range.** Tests that match diagnostics strip `ESC[…m` first.
- **swiftc error waves are real**: a model-file error hid every other file's errors. Which
  of `Draft` and view errors print together is not fixed (the #253 review's raw `--skip`
  build printed only the view errors). A "must fail at line X" nested-build test should leave X
  as the only error (fix the rest by text replacement), and build without `--build-tests`.
- A must-fail phase goes at the end of the existing gated nested build (warm rebuild 4–15 s),
  after `swift test`, never as a second cold build.
- Generated-spelling changes get a short `extends` ADR (precedent: 0034 decision 3). Before
  picking the number, list `docs/adr` on every open PR branch
  (`git ls-tree -r --name-only origin/<branch> docs/adr`): numbers are claimed by unmerged PRs.
- `SafeHTML` is not re-exported: an app model using it needs `import CumulusView`.

**Added 2026-12-08 planning #268 (scaffold prints the SECRET_KEY_BASE step). Re-check before citing.**
- **Printed-step text shared between generators lives on `AuthGenerator`** (`testingProductLine`,
  `secretHint`, `composeSecretLine`); `GenerateScaffold.steps` reads it from there. Plan reuse, not a
  move to a shared type.
- **All three scaffold `stdout.txt` goldens are built from the stock `cumulus new` `configure.swift`**
  (no secrets call), so any step conditional on `configure` shows in all three. `printedSteps` pins
  steps by array index and count.
- **`CUMULUS_UPDATE_GOLDENS=1` is read by every golden suite** (CLI and templates): a plan that offers
  update mode must give a `--filter` and a `git diff --stat` check; hand-editing a `stdout.txt` tail
  is usually safer.
- **A caller's statement about the ledger can be wrong:** the brief for #268 said the M2 README had no
  line for it; an unticked one was already there (filed with the issue). Grep the ledger for the issue
  number before writing "add a line".
- **(#282 review amendment)** `GeneratorTestSupport.runCommand` does not capture stdout and no CLI test
  redirects it, so "does `run()` pass the real file?" is untestable without a seam: plan `run()` as
  `print(try report())` with the work in a returning method (`AuthGenerator.report` precedent). For any
  generator step conditional on scanning an app file, plan the wiring test and a comment/string-aware
  scan up front. Probed sketch: a scalar pass with line-comment / nested-block-depth / string state
  classifies 18 cases correctly in ~35 lines; iterate scalars, not Characters (`\r\n`).
  `g controller` refuses create/update/destroy (GET only) — it has no secrets requirement.
