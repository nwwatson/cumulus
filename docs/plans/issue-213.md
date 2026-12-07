# Issue #213: CLI: `cumulus g model|controller|scaffold`

Planned against `master` at 8aed593 (ADR 0033 merged as PR #244; branch
`automated/issue-213-generators`). "Read" means checked in a source file
during planning. "Probed" means compiled or run: a `cumulus new --path` app
plus `g auth` plus the ADR's scaffold output written by hand for every field
type, built and tested on Swift 6.4.2 (macOS) and on Swift 6.2.4 in a
`swift:6.2-noble` container on its own filesystem, both against a real
MongoDB. Anything marked **unprobed** says so.

## Understanding

Add three generators to `cumulus generate` (alias `g`), exactly as
`docs/adr/0033-generators-model-controller-scaffold.md` decides. Read that
ADR in full before writing code: this plan does not repeat its sample
output, only what it leaves open and where it does not match the code.

- `cumulus g model <Name> [field specs…]` writes `app/models/<Name>.swift`.
- `cumulus g controller <Name> [actions…]` writes a read-only controller, its
  routes file, one page per action and one test file.
- `cumulus g scaffold <Name> <field specs…> [--namespace <ns>]` writes the 13
  files in ADR 0033's table: model, `Draft`, namespace enum, controller,
  routes file, four pages, two components, the error box and two test files.
- All three take `--directory <path>` (default `.`), `--force` and `--skip`.
- All four generators, `g auth` included, write through one writer with one
  policy: `create`, `identical`, `skip`, `force` (ADR 0033 decision 2).
- Nothing existing is edited. Each generator prints the lines to add by hand
  (ADR 0029 decision 5).
- `cumulus routes` marks non-GET routes that skip the form-token check
  (the ADR 0032 follow-up): `RouteEntry.checksFormToken` and a
  `formToken: .skip` marker in the filters column.

The issue body's sample commands are older than the ADR. Under ADR 0033,
`status:Post.Status` and `published_at:date?` are both usage errors.

### What the probe confirmed (both toolchains unless noted)

Every API the ADR's sample output uses exists on `master` and compiles in a
generated app:

| ADR sample uses | Where it is | Result |
|---|---|---|
| `Post.all(on:)`, `Post.find(\.id, id, on:)`, `count(on:)`, `first(on:)` | `Sources/CumulusData/Model+Query.swift` | exists; `find` throws `ModelNotFound`, a 404 |
| `create(on:)`, `save(on:)`, `delete(on:)` | `Model+Write.swift` | exists |
| `ValidationFailed<Post>`, `failed.errors.fullMessages` | `ValidationFailed.swift`, `ValidationErrors.swift` | exists |
| `.presence`, `.unique`, `Index(\.x, unique: true)` | `ValidationRule.swift`, `Index.swift` | exists, with overloads for optional fields |
| `FormOutcome.redirect(to:notice:)`, `.invalid(render(…))` | `Sources/CumulusCore/FormOutcome.swift` | exists |
| `req.form(Post.Draft.self)` | `Forms/Request+Form.swift` | exists; decodes `Int`, `Double`, `Bool`, `Date`, `ObjectID` and their optionals |
| `Resources` with an `ObjectID` param | `Routing/Resources.swift`; BSON's `ObjectId` is `LosslessStringConvertible` | compiles; `P` is inferred as `ObjectID`; `/admin/widgets/nothex` is a 404; the route table prints the param as `ObjectId` |
| `Routes.adminPosts.path(post.id)`, `newPath()`, `editPath(post.id)` in a template | same | compiles in templates |
| `Namespace("admin")` inline | `Routing/Namespace.swift` | exists |
| `context.flash.notice`, `context.csrfTokenField` | `Sources/CumulusView/RenderContext.swift` | exists; `@if let notice = context.flash.notice { … }` compiles |
| `Date.datetimeLocal` | `Forms/Date+DatetimeLocal.swift` | exists |
| `ObjectID.hexString` | BSON, reached through the `ObjectID` alias | compiles in templates and Swift without importing BSON |
| `{ value }` for `Int`, `Double`, `Bool` and optionals | `HTMLBuffer.text(some CustomStringConvertible)` and the optional overload | compiles; a `nil` renders `value=""`; a `Double` 0 renders `0.0` |
| `@if post.featured { checked }` inside a tag | compiler | compiles, as in `Sources/CumulusFixtures/views/components/reminder_fields.html` |
| `<FormErrors messages={ errors } />`, `Layouts.Application(title:)` | AuthTemplate; `cumulus new` layout | exists; the layout emits `csrfMetaTags`, which `TestBrowser` needs |
| `RenderedForm(html, id:)`, `decode`, `unsetFields(of:)`, subscript | `Sources/CumulusTesting/RenderedForm.swift` | exists |
| `TestBrowser`, `absorb`, `headers` | `Sources/CumulusTesting/TestBrowser.swift` | exists |
| `@template()` with no props | compiler | compiles (macOS only; controller pages) |

Results: 34 tests in 5 suites passed on both toolchains (the generated
`App`, `Auth`, `Auth forms` suites plus hand-written scaffold request and
form suites). The round trip `apply(decode(render(filled))) == filled` holds
for every field type, required and optional. The `-> some
AsyncResponseEncodable` actions passed to `Resources` did not trigger the
Swift 6.2.4 hang (#194) in a debug build, because the routes are in their own
file, as ADR 0033 says. The controller generator's shape (below) was probed
on macOS only.

### Where the ADR does not match the code, or is silent

The plan resolves each one as stated. Each is also listed in the PR body
under "ADR 0033 notes" so the ADR's owner can accept or correct it. None is a
reason to stop.

1. **The routes sample does not compile (probed).** ADR 0033 writes
   `Resources(in:, index:, show:, new:, create:, edit:, update:, destroy:)`.
   Swift rejects it: `argument 'new' must precede argument 'show'`. The
   initializer's order is `index, new, create, show, edit, update, destroy`.
   Emit that order, in the scaffold and in `g controller`
   (`index, new, show, edit`).
2. **`g controller` prints nothing in the ADR.** Its test GETs each route, so
   the routes must be in `Routes.body`. Print one step: "In
   app/config/routes.swift, add inside `body`:" followed by each generated
   static's name, one per line. This is acceptance criterion 4 applied to
   the controller.
3. **Defaults in `init()` for non-optional, non-string fields.** The ADR
   shows only `""` and `nil`. Use: `Int` → `0`, `Double` → `0`, `Bool` →
   `false`, `Date` → `now` (the local the sample already declares), `ObjectID`
   → `ObjectID()`. Consequence to record: the new form shows a random id in
   a required `references` field (probed). An optional reference shows a blank.
4. **`bool?`.** A checkbox cannot send `nil` and `false` apart: unchecked is
   absent, which decodes as `nil` for `Bool?`, so a stored `false` becomes
   `nil` on the next save. Refuse `bool?` as a usage error ("a checkbox
   cannot send nil; use bool"). The ADR's refused list does not name it.
5. **`g auth` on the shared writer changes one default behaviour.** The ADR
   says `g auth`'s default is unchanged. It is, for a conflicting file. But
   a re-run over unchanged files now prints `identical` for each and exits
   0, where it used to refuse. That follows from the ADR's own table. Two
   existing tests pin the old behaviour and change (Test Strategy).
6. **Scaffold steps 2 and 4** (`Post.self` in `app.cumulus.models`,
   `db prepare`) are printed in the ADR's sample for a model with no index,
   while `g model` prints its models line only when the model has an index.
   Follow the ADR literally: the scaffold always prints both; `g model`
   prints both only with an index.
7. **`unique` on an optional field** produces a plain unique index, as the
   ADR says. Mongo refuses the second document without the field
   (`ValidationRule.unique`'s doc comment describes this). Emit it as the
   ADR says, without `sparse: true`.
8. **A namespace other than `admin`.** The ADR accepts any single-segment
   namespace but only AuthTemplate holds the `Admin.swift` text. Derive the
   file from that resource for every namespace (Files to Touch,
   `SharedTemplateFiles`), so `admin` is byte-identical by construction.
9. **Names.** The ADR says the model name is PascalCase; PRD Goal 2 writes
   `cumulus g scaffold post`. Accept `Post`, `post`, `blog_post` and
   `BlogPost` and normalize to `Post` / `BlogPost`, with the same function
   that turns `admin/posts` into `Admin` + `Posts` for `g controller`.
10. **Field-spec errors the ADR does not list**, all usage errors: a
    duplicate Swift name (`title:string title:text`, or `category:references`
    beside `categoryID:string`); a Swift keyword as a name; a name starting
    with an upper-case letter or `_`; an unknown modifier; more than three
    `:` parts; `g scaffold` with no field at all (`g model` accepts none).
11. **`CumulusTesting` step.** Apps made before #211 lack the product in
    `AppTests`, and the scaffold's tests import it (the controller's test
    does not). The scaffold prints `AuthGenerator`'s existing conditional
    step when `Package.swift` lacks `CumulusTesting`. Not in the ADR's
    sample; never printed in a fresh app.
12. **The status column.** `identical` is nine characters; `g auth` prints
    `create  ` and `force   ` (eight columns), which tests pin and
    `cumulus new` shares. Keep those two as they are, print `skip    `, and
    print `identical  ` one column wider. The ADR does not pin alignment.
13. **`RouteEntry.checksFormToken` for a GET row.** The ADR does not say.
    Make it mean what its name says: whether a request to the route has its
    token checked. That is `false` for every GET row and for a non-GET row
    inside `Group(formToken: .skip)`. It is the expression
    `Cumulus+Routes.swift` already uses to wrap the handler.
14. **The CLI cannot import the framework's inflector.** `Inflector.pluralize`
    and `String.underscored` are in CumulusCore, which links Vapor; the
    `cumulus-cli` target links only CumulusAssets and ArgumentParser on
    purpose (`Package.swift` comment). The CLI gets its own copy of the three
    small rules (plural, underscore, humanize) and a test pins that they
    agree with the framework's.

## Milestone

**M2** (docs/PRD.md §5; epic #19; kept in M2 by the 2026-12-01 decision).

The Prose need: #218 ports the admin posts screens starting from
`cumulus g scaffold Post … --namespace admin --skip` output and records each
hand edit as evidence about the generator (ADR 0033 "Measured against #218").
PRD Goal 2 names the inner loop `cumulus g scaffold post`. The `cumulus
routes` marker is the ADR 0032 follow-up on the M2 checklist.

## ADR Coverage

- **ADR 0033** (accepted 2026-12-07) covers everything app-developer-facing
  here: the three commands, the field-spec syntax, the file list per
  generator, the write policy, `--directory`/`--force`/`--skip`, the printed
  steps, and `RouteEntry.checksFormToken` with the `formToken: .skip` marker.
- Built on, not changed: ADR 0026 (writes, validations, timestamps), 0027
  (`Draft`, `FormOutcome`, `_method`), 0028 (plain HTML forms, round-trip
  tests, `datetimeLocal`), 0029 decision 5 (generators edit nothing), 0032
  (`TestBrowser`, form-token opt-out), 0007 (template type names), 0010 §6
  (route table).
- **No other new API.** `RouteEntry.checksFormToken` is the only new public
  framework member. Everything in `Sources/cumulus` is internal to the CLI.
- The fourteen points above fill gaps or fix a sample; none adds API the ADR
  does not cover. If the reviewer disagrees on any, the fix is an `extends`
  record for ADR 0033, not an edit to it (docs/adr/README.md).

## Files to Touch

### Framework (`Sources/CumulusCore`)

- `Sources/CumulusCore/Routing/RouteEntry.swift` — add
  `public let checksFormToken: Bool` with a `///` comment (point 13; no
  Rails analogue, say so), and add it to `hash(into:)`.
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — pass
  `checksFormToken: route.method != .GET && route.checksFormToken` when
  building each `RouteEntry`. Hoist that expression into one local used for
  both the handler wrap and the entry, so they cannot drift.
- `Sources/CumulusCore/Routing/RouteTableCommand.swift` — in
  `RouteTableFormat.lines`, the filters cell is the filter names plus
  `formToken: .skip` when `entry.method != .GET && !entry.checksFormToken`,
  joined with `", "`. Update the type's doc comment and the command's `help`.

### CLI (`Sources/cumulus`)

- `Sources/cumulus/GeneratedFile.swift` (new) — the one writer:
  - `struct GeneratedFile { let path: String; let contents: Data }`;
  - `enum WritePolicy { case refuse, skip, force }`;
  - `struct GeneratedFileWriter { let app: URL }` with
    `write(_ files: [GeneratedFile], policy: WritePolicy) throws -> [Outcome]`,
    in two phases: classify every file first (`create` when absent,
    `identical` when the bytes match, otherwise a conflict), throw
    `GeneratorError.filesExist(conflicts)` under `.refuse` before writing
    anything, then create directories and write atomically;
  - `Outcome { path; action: create | identical | skip | force }` with
    `line` (point 12);
  - `struct WriteOptions: ParsableArguments` holding `--force` and `--skip`
    and a throwing `policy()` that returns the `WritePolicy` or throws
    `ValidationError` when both are set. Each command calls `policy()` from
    its own `validate()`: whether ArgumentParser runs an option group's
    `validate()` was not checked.
- `Sources/cumulus/AuthGenerator.swift` — `generate` builds `[GeneratedFile]`
  from the template tree (`files(from:)` plus each file's bytes) and hands
  them to `GeneratedFileWriter`. Signature becomes
  `generate(policy:)` / `generate(policy:from:)` returning
  `[GeneratedFileWriter.Outcome]`; `Written` is removed. Update the type's
  doc comment (it gains `identical` and `--skip`).
- `Sources/cumulus/GenerateAuth.swift` — replace the `force` flag with
  `@OptionGroup var write: WriteOptions`; `validate()` calls
  `write.policy()`. The positional `directory` stays. Update the doc comment.
- `Sources/cumulus/AppGenerator.swift` — `GeneratorError.filesExist`'s
  description names every conflicting file and both flags: "these files
  already exist with different contents (pass --skip to keep them or --force
  to overwrite): a, b". Update the case's doc comment (no longer `g auth`
  only).
- `Sources/cumulus/SharedTemplateFiles.swift` (new) — the single source for
  the two files the scaffold shares with `g auth`, read from the
  `AuthTemplate` resource through `AuthGenerator.templateRoot()`:
  - `formErrors()` returns the bytes of
    `app/views/components/form_errors.html`;
  - `namespaceEnum(_ namespace:)` reads
    `app/controllers/admin/Admin.swift` and replaces `Admin` with the
    namespace's type name and `admin` with its snake-case name. For `admin`
    that is the identity, so the bytes are AuthTemplate's.
- `Sources/cumulus/FieldSpec.swift` (new) — `enum FieldType` (the seven
  types in ADR 0033's table, with `accepted` as the list an error prints),
  `struct FieldSpec` (typed name, Swift name, type, `isOptional`, modifier),
  `FieldSpec.parse(_:)`, and `enum FieldSpecError: Error, Equatable,
  CustomStringConvertible`. Rules: ADR 0033 "Field specs" plus points 4 and
  10. The second `:` part is always the type, so `slug:unique` is an unknown
  type. `references` appends `ID` to the Swift name. An unknown-type message
  lists every accepted type; for `date` it adds "use datetime"; for a
  dotted or capitalized type it adds "enums are written by hand".
- `Sources/cumulus/GeneratorNames.swift` (new) — every derived name in ADR
  0033 decision 6, from a model or controller name and an optional
  namespace: type, plural, snake-case forms, collection, controller, route
  static, routes file, view directory, page and component type names, form
  ids (`post_form`, `delete_post_form`), test suite names. Holds the CLI's
  copies of the plural, underscore and humanize rules (point 14) and the
  name normalizer (point 9). Refuses a nested namespace (`admin/blog`,
  `Admin::Blog::Posts`) and a name that is not an identifier, with a typed
  error.
- `Sources/cumulus/ModelEmitter.swift` (new) — `Post.swift` as ADR 0033
  shows it. Omit `indexes` and `validations` when empty. A `references`
  field always gets `Index(\.<name>ID)`; `index` on it adds nothing, `unique`
  makes that one index unique.
- `Sources/cumulus/ScaffoldEmitter.swift` (new) — the other scaffold files:
  `Post+Draft.swift`, the controller, the routes file (point 1), the four
  pages, the item and fields components, and the two test files. One
  function per file, each from the parsed arguments to a `String`. Shapes
  the ADR leaves out are fixed under "Output the ADR does not show" below.
- `Sources/cumulus/ControllerEmitter.swift` (new) — the controller, its
  routes file, one page per action and the test file (ADR 0033
  "`cumulus g controller`").
- `Sources/cumulus/GenerateModel.swift`, `GenerateController.swift`,
  `GenerateScaffold.swift` (new) — the `ParsableCommand`s. Each has the name
  argument, the remaining positionals (field specs or actions),
  `@Option var directory = "."` resolved with `Dev.applicationDirectory`,
  `@OptionGroup var write: WriteOptions`, and for the scaffold
  `@Option var namespace: String?`. `validate()` parses everything and turns
  a `FieldSpecError` or a name error into `ValidationError`, so it is a
  usage error (exit 64) before any file is read. `run()` plans the files,
  writes them, prints each outcome's line, then the steps. Each type holds
  its printed steps as a static function over the parsed arguments (and the
  text of `configure.swift` / `Package.swift` for the conditional steps), as
  `AuthGenerator.instructions(manifest:)` does, so tests apply the same
  strings.
- `Sources/cumulus/CLI.swift` — add the three commands to
  `Generate.subcommands`; drop `model`, `controller`, `scaffold` from
  `GeneratePending`'s doc comment and argument help.

### Tests

- `Tests/CumulusCoreTests/RouteTableCommandTests.swift` — the `entry` helper
  gains `checksFormToken`; new cases (Test Strategy).
- `Tests/CumulusCoreTests/FormTokenTests.swift` — one case asserting
  `routeTable`'s `checksFormToken` for a table that has a skipped group
  (the file already declares such tables).
- `Tests/CumulusFixturesTests/FixtureAppTests.swift` — add a
  `checksFormToken` line to `theRouteTableIsTheFixturesFiveRoutes`.
- `Tests/CumulusCLITests/GeneratorTestSupport.swift` (new) — the helpers now
  private in `GenerateAuthCommandTests` (`run`, `snapshot`, `makeApp`,
  `withApp`, `withTemporaryDirectory`, `generatedDatabaseURL` taking the
  database name, `dropDatabase`, `repoRoot`), moved so the new suites share
  them, plus the golden helper.
- `Tests/CumulusCLITests/GenerateAuthCommandTests.swift` — use the shared
  helpers and the new writer API; change the two tests point 5 names.
- `Tests/CumulusCLITests/GeneratedFileWriterTests.swift` (new).
- `Tests/CumulusCLITests/FieldSpecTests.swift` (new).
- `Tests/CumulusCLITests/GeneratorNamesTests.swift` (new).
- `Tests/CumulusCLITests/GenerateModelCommandTests.swift`,
  `GenerateControllerCommandTests.swift`,
  `GenerateScaffoldCommandTests.swift` (new) — the last holds the gated
  nested build.
- `Tests/CumulusCLITests/Goldens/**` (new) — the pinned output, one
  directory per argument set, each mirroring the app tree plus `stdout.txt`.
- `Package.swift` — `CumulusCLITests` gains `exclude: ["Goldens"]` (golden
  `.swift` files must not compile into the test target) and the
  `"CumulusCore"` and `"CumulusTemplates"` target dependencies for the
  agreement tests. Both are targets of this package: no new package
  dependency.

### Docs

- `.claude/skills/cumulus-conventions/SKILL.md` — a subsection for the three
  generators and the write policy; `g auth` gains `--skip` and `identical`;
  the `cumulus routes` bullet gains the marker.
- `docs/issues/m2/README.md` — tick `#213` and its sub-box "ADR 0032
  follow-up: `cumulus routes` shows form-token opt-outs" (last step).
- `.claude/agent-memory/issue-planner/**` — committed with the PR (it is
  versioned on purpose; stage explicit paths).

### Output the ADR does not show

Fixed here so the emitters and goldens have one answer. All of it was
compiled and run in the probe.

- **`index.html`**: `@template(posts: [Post])`, the application layout with
  title "Posts", `@if let notice = context.flash.notice { <p>{ notice }</p> }`,
  `<h1>Posts</h1>`, then for each post the item component and a
  "Show this post" link, then a "New post" link to `newPath()`.
- **`show.html`**: `@template(post: Post)`, the notice line, the item
  component, "Edit this post" (`editPath(post.id)`), "Back to posts", and
  the delete form the ADR describes (`id="delete_post_form"`).
- **`new.html`**: the ADR's edit page without `_method`, posting to
  `path()`, title "New post", button "Create post", link "Back to posts".
- **`post_item.html`**: one `<p><strong>Label:</strong> { value }</p>` per
  field, values by type as the ADR says; a `Bool` is
  `@if post.featured { Yes } @else { No }`.
- **`post_fields.html`**: per type as ADR 0033's table. A checkbox is
  `<label><input type="checkbox" name="featured" value="1" @if post.featured { checked }> Featured</label>`.
  A required date is `value={ post.startsAt.datetimeLocal }`; a reference is
  `name="categoryID"`, `value={ post.categoryID.hexString }` (optional:
  `?.hexString`), label "Category". Labels are the humanized Swift name
  (`publishedAt` → "Published at"), without the `ID` of a reference.
- **`Post.filled`**: `static var filled: Post` in an `extension Post` at the
  top of the request test file. Strings are the field's label; `Int` 42;
  `Double` 1.5; `Bool` true; dates `Date(timeIntervalSince1970: 1_767_323_045)`
  (whole seconds); ids `ObjectID()`; every optional set.
- **Request tests** take paths from the route value
  (`Routes.adminPosts.path(post.id).description`), not literals, so the path
  segment has one source: the framework's own rule. A private
  `fields(_ post: Post) -> [(String, String)]` builds the posted pairs from a
  model value (`String(post.count)`, `post.publishedAt?.datetimeLocal ?? ""`,
  `post.categoryID.hexString`; a `true` `Bool` is `("featured", "1")`, a
  `false` one is left out). "create valid" posts `fields(.filled)`, expects
  303 to the stored document's show path, compares the stored model with
  `filled` after copying `id`, `createdAt` and `updatedAt`, and follows the
  redirect to see the notice. "update" changes the first field by type
  (`"Changed"`, 43, 2.5, `false`, a day later, a new id). "create invalid"
  blanks the first `.presence` field and expects 422, the label plus
  `can&#39;t be blank</li>` in the body, and no document; it is emitted only
  when there is such a field. "destroy" posts `_method=delete`, expects 303
  to the index and the notice there.
- **Controller pages** are `@template()` then Rails' two lines. The
  controller test asserts 200 and that the body contains
  `<h1>Posts#about</h1>`; `show` and `edit` are requested with id `"1"`.
- **Line length.** A generated app is linted with `lineLength: 110`. Every
  statement whose length depends on a name is emitted one argument per line
  or through one greedy wrapper at 110 columns (the `self.init(…)` call,
  `Post.filled`, `indexes`, `validations`, the `Resources(…)` call, the
  redirects). Long lines inside a multi-line string literal in the emitter's
  own source are not flagged by `swift format lint` (probed).

## Order of Operations

0. **Start clean.** `git fetch origin && git rebase origin/master`;
   `swift build`. Re-read ADR 0033.

1. **`cumulus routes` marker (framework, independent of the rest).**
   `RouteEntry`, `Cumulus+Routes.swift`, `RouteTableFormat`, and their tests.
   Check: `swift test --filter "RouteTableCommandTests|FormTokenTests|FixtureAppTests"`.

2. **The writer, and `g auth` on it.** `GeneratedFile.swift`; rewrite
   `AuthGenerator.generate`; `GenerateAuth` options; the `filesExist`
   message. Move the test helpers to `GeneratorTestSupport.swift`. Add
   `GeneratedFileWriterTests`; update `GenerateAuthCommandTests`.
   Check: `swift test --filter "GenerateAuthCommandTests|GeneratedFileWriterTests"`.

3. **Field specs and names.** `FieldSpec.swift`, `GeneratorNames.swift`,
   their tests, and the `Package.swift` test-target dependencies.
   Check: `swift test --filter "FieldSpecTests|GeneratorNamesTests"`.

4. **`g model`.** `ModelEmitter.swift`, `GenerateModel.swift`, register it in
   `CLI.swift`, the golden helper, `Goldens/model-post/`, and
   `GenerateModelCommandTests`. Add `exclude: ["Goldens"]`.
   Check: `swift test --filter GenerateModelCommandTests`, then
   `swift format lint --strict --recursive Tests` (it lints the golden).

5. **`g scaffold`.** `SharedTemplateFiles.swift`, `ScaffoldEmitter.swift`,
   `GenerateScaffold.swift`, its two golden sets and the ungated tests.
   Iterate on the output in a scratch app, not through the gated test: the
   recipe is in Risks. Check: `swift test --filter GenerateScaffoldCommandTests`.

6. **`g controller`.** `ControllerEmitter.swift`, `GenerateController.swift`,
   its golden set and tests. Check: `swift test --filter GenerateControllerCommandTests`.

7. **The gated nested build.** Add `generatedScaffoldBuildsAndItsTestsPass`.
   Check, with Mongo running:
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter GenerateScaffoldCommandTests`.

8. **Docs.** SKILL.md.

9. **Gate.**
   - `bin/check`.
   - `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` with
     Mongo running.
   - The Linux proof in a named `swift:6.2-noble` container on its own
     filesystem, with a `timeout`: feed it `git archive "$(git write-tree)"`
     (a macOS `tar` adds AppleDouble `._*` files), set
     `CUMULUS_TEST_MONGO_URL` to a reachable server
     (`mongodb://host.docker.internal:27017/…` worked during planning), and
     run `CUMULUS_GENERATOR_BUILD=1 swift test --filter
     GenerateScaffoldCommandTests`. A clean container build may print the
     harmless `Corrupted JSON` line (ADR 0017).
   - State all three results in the PR body, with the "ADR 0033 notes" list.

10. **Ledger, last.** Tick `#213` and its sub-box in
    `docs/issues/m2/README.md`. Commit the agent memory in the same commit,
    staging explicit paths.

## Test Strategy

All Swift Testing. No mocked driver anywhere: the only database use is the
nested app's own tests against real Mongo, which skip cleanly when it is
absent.

### Framework

`RouteTableCommandTests` (`@Suite("Route table command")`):
- **"marks a non-GET route that skips the form-token check"** — a table with
  a skipped POST with no filters, a skipped POST with one filter, a checked
  PATCH and a GET with `checksFormToken: false`. Pins the four lines whole:
  `formToken: .skip` alone in the filters column, `LoadSite, formToken: .skip`
  after a filter, nothing added on the checked row or the GET row, columns
  still aligned, no trailing space.
- The two existing table tests keep their expected lines unchanged (their
  `entry` helper passes `checksFormToken: method != .GET`): proof that
  ordinary tables print as before.

`FormTokenTests`: **"the route table records which routes are checked"** —
registers an existing table with a `Group(formToken: .skip)` and asserts
`checksFormToken` per row: `false` on GETs, `false` on the skipped POST,
`true` on a checked one.

`FixtureAppTests`: `table.map(\.checksFormToken) == [false, false, false,
true, true]`.

### Writer — `GeneratedFileWriterTests` (`@Suite("Generated file writer")`)

One test per row and column of ADR 0033 decision 2's table, each on a temp
directory, each asserting outcomes, bytes on disk and the printed line:
- absent → `create` under all three policies;
- same bytes → `identical`, file untouched (modification date kept), under
  all three;
- other bytes under `.refuse` → `GeneratorError.filesExist` naming every
  conflicting path in input order; nothing written, including files that
  would have been `create`;
- other bytes under `.skip` → `skip`, bytes kept, the other files created;
- other bytes under `.force` → `force`, bytes replaced;
- the error's description names both `--skip` and `--force`;
- `WriteOptions`: `--skip --force` together is a usage error
  (`CumulusCLI.exitCode(for:) == .validationFailure`) on each of the four
  commands, parsed with `parseAsRoot`.

### `g auth` on the writer — `GenerateAuthCommandTests`

Existing tests and why each change is not a regression:
- `parsesTheCommand`: reads `write.force`; adds `--skip`; the "other
  generators keep the milestone message" half switches from
  `["g", "model", "Post"]` to `["g", "job", "Welcome"]`, because `model` is
  now a real generator (the ADR's "`GeneratePending` stops answering").
- `bareGeneratePrintsTheGeneratorHelp`: also expects `model`, `controller`,
  `scaffold` in the help.
- `refusedRerunExitsNonZero` → **"a re-run over unchanged files is
  identical; an edited file is refused"**: an unchanged re-run exits 0 with
  every line `identical`; after editing one generated file a re-run fails
  with the new message naming that one file, and the snapshot is unchanged;
  `--skip` then keeps the edit; `--force` restores the template's bytes.
  This is ADR 0033 decision 2 applied to `g auth` (point 5).
- `generatedAuthBuildsAndItsTestsPass` (gated): the re-run assertion changes
  from "throws `filesExist(all)`" to "every outcome is `identical`, snapshot
  unchanged". Same reason.
- `writesEveryFileIntoAnApp`, `refusesExistingFilesAndWritesNothing`,
  `forceOverwritesAndPrintsForce`, `skipsArtifactsPlantedInTheTemplate`:
  mechanical moves to `generate(policy:)` and `Outcome.action`; their
  planted files differ in bytes, so the behaviour they pin is unchanged, and
  the `create  ` / `force   ` line pins stay as written.

### Field specs — `FieldSpecTests` (`@Suite("Field specs")`)

Parameterized where it reads well:
- each of the seven types, required and optional, maps to the Swift type in
  ADR 0033's table; a bare `title` is `string`;
- `published_at` → `publishedAt`; `bodyHTML` stays; `category:references` →
  `categoryID`;
- `unique` and `index` parse; any other modifier is an error;
- **"an unknown type is a usage error naming the accepted types"**: for
  `status:Post.Status`, `published_at:date?` and `x:uuid`, through
  `CumulusCLI.parseAsRoot(["g", "model", "Post", spec])`: exit code
  `.validationFailure`, and the message contains every accepted type name;
  `date` also says to use `datetime`. Same through `g scaffold`.
  (Acceptance criterion 5.)
- refused names: `id`, `createdAt`, `created_at`, `updatedAt`, `class`,
  `Title`, `_x`, `1x`, `a-b`, an empty name;
- `bool?`; a duplicate Swift name; four `:` parts.

### Names — `GeneratorNamesTests` (`@Suite("Generator names")`)

- ADR 0033 decision 6's table, with and without `--namespace admin`, for
  `Post`; and `Category` → `categories`; `StockItem` → `stock_items`,
  `Admin.StockItemsController`, `adminStockItems`,
  `admin_stock_items_routes.swift`, `AdminStockItemsIndex`,
  `AdminStockItemItem`, `stock_item_form`.
- `post`, `blog_post`, `BlogPost` normalize; `Admin::Posts` and
  `admin/posts` give the same names; a nested namespace is refused.
- **Agreement with the framework**, over a word list that includes
  `Category`, `Box`, `Status`, `StockItem`, `HTMLPage`: the CLI's plural
  equals `Inflector.pluralize`, its underscore equals `String.underscored`
  (so a view directory equals the `Resources` path segment), and each page
  and component type name equals
  `TemplateTypeName.derive(fromViewPath:)` of the path the emitter writes.

### Emitters — golden files

`Tests/CumulusCLITests/Goldens/<set>/` holds the exact bytes of every file
the command plans, at its app-relative path, plus `stdout.txt` (the outcome
lines and the printed steps for a fresh `cumulus new` app). The helper
compares both ways (a planned file with no golden, and a golden with no
planned file, both fail), prints the first differing line, and rewrites the
set when `CUMULUS_UPDATE_GOLDENS=1` — the variable `bin/check` already
refuses, so the gate never blesses. Sets:

| Set | Command |
|---|---|
| `model-post` | `g model Post title:string body:text published_at:datetime? slug:string:unique` (ADR 0033's sample) |
| `scaffold-admin-post` | `g scaffold Post title:string body:text published_at:datetime? --namespace admin` (ADR 0033's sample) |
| `scaffold-admin-stock-item` | every field type, required and optional, with a `unique` and an `index`, `--namespace admin` (the nested build's scaffold; the exact field list is a constant the gated test shares) |
| `scaffold-gadget` | `g scaffold Gadget name:string` (no namespace: `PostsController`-style names) |
| `controller-admin-reports` | `g controller Admin::Reports index show edit about` |

Because the goldens sit under `Tests/`, `bin/check`'s
`swift format lint --strict --recursive Tests` lints every golden `.swift`
file on every run, without a nested build.

Per-suite cases beside the goldens:

`GenerateModelCommandTests` (`@Suite("cumulus g model")`): parses the
command, `--directory`, `--force`, `--skip`; writes into a `cumulus new` app
and matches the golden; prints the models and `db prepare` steps with an
index and nothing without one; a model with no fields omits `indexes` and
`validations`; refuses a directory that is not an application
(`DevError.notAnApplication`), writing nothing.

`GenerateScaffoldCommandTests` (`@Suite("cumulus g scaffold")`):
- the file list, in ADR 0033's table order, with and without a namespace;
- **"shares Admin.swift and form_errors.html with g auth, byte for byte"**:
  the planned bytes equal the AuthTemplate resource's files;
- **"runs after g auth without a flag"**: `g auth`, then the scaffold with
  the default policy; the two shared files print `identical`, the rest
  `create`;
- **"`--skip` keeps an existing model"**: plant a different
  `app/models/Post.swift`; default refuses and writes nothing; `--skip`
  prints `skip` for it and `create` for the rest;
- a non-`admin` namespace derives its enum (`enum Staff {}` at
  `app/controllers/staff/Staff.swift`);
- the secrets step is printed only when `configure.swift` lacks
  `secrets.configure()`; the CumulusTesting step only when `Package.swift`
  lacks it; the routes step names `Group(before: StartFormToken()) { adminPosts }`;
- the fields component and `Draft` name the same fields in the same order,
  and the textarea value starts on the line after the tag;
- no field is a usage error;
- **"generated Swift stays within 110 columns"**: for the golden sets and a
  set with a 30-character model name and 30-character field names, no line
  of any emitted `.swift` file is longer than 110.

`GenerateControllerCommandTests` (`@Suite("cumulus g controller")`):
`Admin::Posts` and `admin/posts` plan the same files; REST read roles become
one `Resources` in initializer order and any other name a `Get`; only
non-REST actions gives no `Resources`; `create`, `update` and `destroy` are
each a usage error whose message says a write action is the scaffold's job;
no action is a usage error; the printed step lists each static.

### The gated nested build (acceptance criteria 2, 3 and 6)

`generatedScaffoldBuildsAndItsTestsPass` in `GenerateScaffoldCommandTests`,
`.enabled(if: CUMULUS_GENERATOR_BUILD == "1")`, `.timeLimit(.minutes(30))`,
modelled on `generatedAuthBuildsAndItsTestsPass`:

1. `cumulus new` into a temp directory with a `--path` dependency on the
   repo.
2. `AuthGenerator` (so the shared files are `identical`, as #218 will see).
3. `g model Tag name:string:unique`.
4. `g controller Admin::Reports index show edit about`.
5. `g scaffold StockItem <every type> --namespace admin` and
   `g scaffold Gadget name:string`.
6. Apply every generator's printed steps to `routes.swift` and
   `configure.swift`, from the same static strings the commands print.
7. `swift format lint --strict` over the app's `app` and `Tests`.
8. `swift build --build-tests`: models, controllers, routes and every
   template compile (criterion 2).
9. When Mongo is reachable, `swift test --skip-build` with
   `CUMULUS_TEST_MONGO_URL` pointing at a database of its own,
   `cumulus_generated_213`, dropped afterwards: the scaffold's request tests
   (index, show, new, create valid, create invalid 422, edit, update,
   destroy) and form round trips pass (criteria 3 and 6), beside the auth
   and controller suites. When Mongo is absent the build and lint still run
   and the test step is skipped, as the auth test does.

No existing golden under `Tests/CumulusTemplatesTests/Goldens/` changes.

## Non-Goals

- `g job`, `g mailer`, `g migration`, `cumulus d`, overridable generator
  templates (the issue's Out of scope; `GeneratePending` keeps answering the
  first three).
- Editing `routes.swift`, `configure.swift` or `Package.swift`. The
  generators print; they never insert (ADR 0029 decision 5).
- Enum fields, a `date` type, nested namespaces, an inflection table for
  irregular plurals, `belongs_to` accessors (ADR 0033 decisions 4 and 6).
- Auth-aware generated tests, or detecting `Authentication.swift` (decision 5).
- `--skip-model` or a `scaffold_controller` command (decision 2).
- A select for `references`, layout choice, pagination, search, Turbo
  frames or streams, styling. #218 records what it needs as evidence.
- A model test for `g model` (the ADR: an empty test proves nothing).
- Giving `g auth` a `--directory` option, or changing its positional
  directory. Only its write policy changes.
- Moving `AuthTemplate` files, or copying `Admin.swift` /
  `form_errors.html` into a second resource tree.
- Making `cumulus-cli` depend on CumulusCore, CumulusData or
  CumulusTemplates, or moving `Inflector` into a lower target. The CLI keeps
  its three small rules and the agreement test. If the copies grow, file a
  follow-up to share them through a dependency-free target.
- Using CumulusTemplates text templates for the emitters (decision 1).
- Changing `Resources`' parameter types, or adding any route initializer
  overload (#194; never switch `some` to `any`).
- A sixth column, a header or a legend in `cumulus routes`; showing the
  marker on GET rows; any way to turn the check back on.
- Detecting every possible name collision (a field named like a generated
  member, a model named like a framework type). The compiler reports those.
- Editing ADR 0033. The fourteen points go in the PR body; a correction is
  a new `extends` record.
- Running the scaffold in prose-swift. That is #218.

## Risks

- **Emitter output only compiles inside a nested build.** The gated test
  takes about four minutes. Iterate in a scratch app instead:
  `.build/debug/cumulus new <scratch>/probe --path "$PWD"`, run the
  generators with `--directory`, apply the printed lines, then
  `swift build --build-tests` and
  `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_generated_213_probe swift test`
  there (cold build about two minutes, then seconds). Copy nothing back by
  hand: the emitters are the source, and the goldens are rewritten with
  `CUMULUS_UPDATE_GOLDENS=1`. Drop the probe database afterwards.
- **Name-dependent line length.** A long model or field name can still push
  a single identifier past 110 columns; the plan bounds it with the wrapper
  and the 30-character test, not for every possible name.
- **Three copies of small naming rules** (plural, underscore, humanize) in
  the CLI. Plural and underscore are pinned against the framework's. The
  humanize rule (`Sources/CumulusData/ValidationErrors.swift`, `humanized`
  and `words`) is internal to CumulusData; it is pinned only through the
  nested build, where the generated 422 test expects the label the
  framework produces. Copy the rule as written there.
- **Swift 6.2.4 hang (#194).** Converting a `-> some` action to `Resources`'
  `-> any` parameter hangs the compiler when both are compiled together.
  The generated routes file is separate from the controller, and the debug
  build was probed clean on 6.2.4. Keep routes out of the controller file
  and out of the test files, and never declare a private template beside a
  controller in a generated test. A hang has no error message: always give
  container builds a `timeout`. Release builds rely on the generated
  Dockerfile's `-no-whole-module-optimization`.
- **Existing `g auth` tests change meaning** (point 5). The reviewer should
  see the ADR's table cited beside each changed assertion.
- **Shared test database.** The nested app's request tests delete every
  document in their collections. They must run against
  `cumulus_generated_213`, never the shared `cumulus_test`. Test suites in
  the nested app run in parallel with each other; each generated suite is
  `.serialized` and owns its collection, so the model names in the gated
  test must not collide with `Note`, `User` or `Session`.
- **`DriverBoundaryTests` scans every `.swift` under `Sources`**, emitters
  included. Generated code and tests import only Cumulus modules, Vapor,
  Foundation and Testing, and so must every string the emitters hold.
- **Golden `.swift` files are linted but not compiled** outside the nested
  build. Only `scaffold-admin-stock-item`, `scaffold-gadget`,
  `controller-admin-reports` and the `Tag` model are compiled there; the two
  ADR-sample sets share every code path with them but are checked by eye
  against the ADR.
- **Case-sensitive paths.** Linux distinguishes `app/controllers/admin/` from
  `Admin/`. Every path comes from `GeneratorNames` in snake case; the
  container run is the proof.
- **`TestBrowser` needs `<meta name="csrf-token">`**, which the `cumulus
  new` layout emits. An app whose `Layouts.Application` was renamed or lost
  the tag fails to compile or fails its generated write tests; that is the
  developer's edit to make and the tests say where.
- **The controller generator's shape was probed on macOS only.** It uses the
  same `some`-returning actions and separate routes file as `g auth`; the
  container run in step 9 covers it.
- **A random id in a required `references` field** on the new form (point 3)
  is likely to be the first thing #218 or a reviewer questions. It is the
  ADR's type table applied literally.

## Complexity Assessment

**High.** One small framework change, but the CLI work adds a spec parser, a
naming layer, a shared writer that changes `g auth`'s tested behaviour, and
emitters for about twenty files whose output only compiles inside a nested
consumer build and must pass its own Mongo-backed tests and a strict lint
for any argument set, on two toolchains.
