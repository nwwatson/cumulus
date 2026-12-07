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

## Amendment (PR #248 review, 2026-12-07)

The review (`/private/tmp/claude-502/s/011353705137/scratchpad/review-248.md`,
of commit faf4894) found one blocker, five should-fix items and four nits,
all from argument sets the goldens and the gated build do not cover. The
user approved fixing all of them on this branch
(`automated/issue-213-generators`). This amendment covers only those, plus
the record and docs they make necessary. It adds no framework API.
Milestone and Non-Goals above are unchanged except where this section says
so. "Read" and "probed" mean what they mean at the top of this plan.

### What each fix means

1. **Controller file basenames (blocking).**
   - Swift refuses two source files with one basename in a module
     (`error: filename "PagesController.swift" used twice`, observed by the
     review). A namespaced controller is written to
     `app/controllers/<ns>/<Plural>Controller.swift`, so it collides with a
     top-level controller of the same plural. A `cumulus new` app has
     `PagesController.swift` and `HealthController.swift`; prose-swift has
     `app/controllers/PostsController.swift` (read), which is the name #218's
     scaffold writes.
   - **The rule:** a namespaced controller's file is
     `app/controllers/<ns>/<Namespace><Plural>Controller.swift`
     (`admin/AdminPostsController.swift`). The type stays
     `Admin.PostsController`; nothing else about the file changes. A
     controller without a namespace keeps `<Plural>Controller.swift`. Both
     `g scaffold` and `g controller` get it from
     `GeneratorNames.controllerPath`.
   - **The other generated Swift files, checked one by one:**

     | File | Can it collide by basename alone? |
     |---|---|
     | `app/models/Post.swift`, `Post+Draft.swift` | Only with a hand-written file of that name elsewhere under `app/`. No generator writes one. |
     | `app/controllers/admin/Admin.swift` | Only with a file named for a type `Admin`, which is a type clash as well; the compiler reports both. |
     | `app/config/admin_posts_routes.swift` | Already unique: the namespace is in the name. An un-namespaced `AdminPost` scaffold writes the same path, and the writer refuses it. |
     | `Tests/AppTests/*.swift` | One flat directory in another module: the same basename is the same path, so the writer sees it. |
     | compiled template outputs | Named by type (`AdminPostsIndex.swift`); the new controller basename `AdminPostsController` cannot equal a page or component type the same run writes. |

     So the rename is the only change to a generated name. The new name
     opens no new clash: `AdminPostsController.swift` at the top level means
     an un-namespaced `AdminPost` scaffold, which already cannot coexist
     with `Post --namespace admin` (same routes file, same `Routes.adminPosts`,
     same `AdminPostsIndex`).
   - **A second line of defence in the writer**, for the cases a name cannot
     fix (a hand-written `app/lib/Post.swift`): before anything is written,
     for every planned `.swift` file under `app/`, look for another `.swift`
     file under `app/` with the same basename at a different path, and for
     two planned files that share one. Any hit refuses the run under every
     policy (`--skip` and `--force` cannot resolve it), with
     `GeneratorError.basenameTaken` naming both paths of each pair. This is
     the review's "smallest" option, kept beside the rename. It is in the
     shared writer, so `g auth` gets it too.
   - **AuthTemplate's own admin controllers** (`admin/SessionsController.swift`,
     `SetupController.swift`, `DashboardController.swift`) are **not
     renamed**. They do not break in either known app: a `cumulus new` app
     has no top-level controller of those names, and prose-swift already
     holds all three under `app/controllers/admin/` with no top-level twin
     (read). An app that does have a top-level `SessionsController.swift`
     now gets the writer's refusal instead of a build error. Renaming them
     would change `generatedAuthFiles` and the files #216 already ported;
     if that is wanted, it is a follow-up issue.

2. **`--namespace superadmin`.** `SharedTemplateFiles.namespaceEnum` chains
   two replacements, so the `admin` inside the freshly inserted `Superadmin`
   is replaced again. Replace in one pass, so inserted text is never
   scanned: split the template on `Admin`, replace `admin` inside each
   piece, and join the pieces with the type name. Nit 1 is fixed in the
   same line: the lower-case replacement is the namespace as words
   (`super admin`), not its snake-case name. For `admin` both replacements
   are still the identity, so the bytes are still AuthTemplate's.

3. **A field named `draft`.** `apply(_ draft: Draft)` emits
   `draft = draft.draft`, where the left side is the parameter. Emit
   `self.<name> = draft.<name>` on every line of every `apply`, one code
   path, not a special case. ADR 0033's sample shows the bare form; ADR 0034
   records the change. No other generated scope has this fault (read: the
   controller reaches fields through the model variable, the model's
   `init()` passes them as labels, the tests through `fields(_:)`; a field
   named `filled` beside `static var filled` compiles, probed).

4. **Model names.** Three separate faults, three answers:
   - **The variable form is unusable.** Controllers and templates name one
     record `lowerFirst(Type)`. Refuse, as a usage error, a model whose
     variable is a Swift keyword (`FieldSpec.keywords`: `Case`, `Class`,
     `Import`, `Return`, `Default`, `Protocol`, `Extension`, `Self`, `Any`,
     …) or a name the generated controller and pages already bind: `req`,
     `id`, `failed`, `errors`, `notice`, `context`, `buffer`, `children`,
     `layout`. The message names the model and says why.
   - **The generated tests' own locals and types** (`form`, `page`, `html`,
     `draft`, `browser`, `answer`, `stored`, `struct Answer`, …). Cheaper to
     make collision-proof than to refuse: in the two generated test files
     the record is never named after the model. The local is `record`
     everywhere `names.singularVariable` is used today, and the helper
     parameter in `fields(_:)` likewise. With the next point, no model name
     can meet a test local or the nested `Answer`.
   - **Names another imported module also exports** (`Flag`, `File`,
     `Client`, `Option`, `Content`, `Session`, `Tag` from Testing, …).
     **Qualify, do not refuse:** the generated tests spell the model
     `App.<Type>` in every position (`extension App.Flag`, `App.Flag.filled`,
     `App.Flag.Draft.self`, `App.Flag.find(…)`). This is what the generated
     `AuthTests` already do for `App.Session`. It also resolves a model
     named `Answer` against the suite's private `Answer`. A list of other
     modules' exports would never be complete; qualifying needs none.
     **Unprobed** beyond the `App.Session` precedent: step A4 builds `Flag`,
     `Answer`, `Form` and `Page` in a scratch app before the goldens are
     regenerated.
   - **Type names the generated app code itself spells** cannot be
     qualified away, because a model of that name shadows the framework
     type inside the app module (`func index(_ req: Request)` would mean
     the model). Refuse, as a usage error, a model named for a type the
     emitters write unqualified: `Request`, `Controller`, `Routes`,
     `Resources`, `Namespace`, `Get`, `Index`, `ValidationRule`,
     `ValidationFailed`, `FormOutcome`, `ObjectID`, `Date`, `String`, `Int`,
     `Double`, `Bool`, `Draft`, `Layouts`, `FormErrors`, `Application`,
     `Database`, `App`, and the namespace's own type (`Admin` with
     `--namespace admin`). The implementer completes the list by reading
     the emitters; a test (below) keeps it honest.
   - `g controller` names get the reserved-type check only (a controller
     has no record variable).

5. **Optional `unique` fields get a sparse unique index.**
   `Index.init(_:unique:sparse:)` exists (read,
   `Sources/CumulusData/Index.swift`; `sparse: Bool = false`), and
   `ValidationIntegrationTests` already runs a
   `Index(\.handle, unique: true, sparse: true)` model against Mongo. Emit
   `Index(\.code, unique: true, sparse: true)` when the field is optional
   and `unique`, `references?` included. A required unique field stays
   `Index(\.slug, unique: true)`. An optional field with `index`, and a
   plain reference, stay non-sparse: the review's fault is about
   uniqueness only. This reverses point 7 of this plan's Understanding and
   one line of ADR 0033; ADR 0034 records it.

6. **zsh and `?`.** `cumulus g model Post published_at:datetime?` dies in
   zsh with `no matches found` before the CLI runs. Add one sentence to the
   `discussion` of `GenerateModel` and `GenerateScaffold`: "In zsh, quote a
   spec that ends in ?: 'published_at:datetime?'." Quote the examples in
   SKILL.md. ADR 0033's unquoted samples stay (accepted ADRs are not
   edited); ADR 0034 says to quote.

**The four nits: all taken.**
- Nit 1 (`The super_admin's controllers.`): fixed with item 2.
- Nit 2 (`GeneratorNames`' comment claims the humanize copy is pinned
  against the framework): correct the comment. It is pinned by string
  literals in `GeneratorNamesTests` and by the nested build's 422 test.
  A real agreement test would need `@testable import CumulusData` and a
  model in `CumulusCLITests`; not worth it for one rule.
- Nit 3 (a directory at a target path, or a file where a parent directory
  is needed, fails part-way): classify both in the writer's first phase and
  refuse under every policy with `GeneratorError.pathBlocked`, beside the
  basename check.
- Nit 4 (a commented-out `secrets.configure()` suppresses the step): look
  for the call only on lines whose trimmed text does not start with `//`.

### ADR Coverage (amendment)

Items 1 and 5 change what ADR 0033 decided (its file tables; "`unique` adds
`Index(\.x, unique: true)`"). Items 3 and 4 change generated text and add
refusals the ADR does not list. Accepted ADRs are never edited
(`docs/adr/README.md`), so this amendment adds **ADR 0034**, accepted
2026-12-07, amending 0033. 0034 is the next free number (read: `ls
docs/adr`). Text to write, as
`docs/adr/0034-generator-file-names-and-sparse-unique-indexes.md`:

```markdown
# 0034 — Generators: controller file names, sparse unique indexes, refused model names

**Status:** accepted · 2026-12-07 · amends 0033 (the scaffold and controller
file tables; the `unique` modifier; the `apply` sample; the refused names)

Issue #213. The review of PR #248 built ADR 0033's generators with argument
sets its samples did not cover. Four of its findings change what 0033
decided or showed.

## Decisions

### 1. A namespaced controller's file carries the namespace in its name

| | ADR 0033 | Now |
|---|---|---|
| `g scaffold Post --namespace admin` | `app/controllers/admin/PostsController.swift` | `app/controllers/admin/AdminPostsController.swift` |
| `g controller Admin::Posts` | the same | the same |
| without a namespace | `app/controllers/PostsController.swift` | unchanged |

The type is still `Admin.PostsController`, and every other name in 0033
decision 6 stands.

Swift refuses two source files with the same basename in one module
(`filename "PostsController.swift" used twice`). A public site and its admin
both having a `PostsController` is the ordinary case, not an edge: a
`cumulus new` app has `PagesController.swift`, and prose-swift already has
`app/controllers/PostsController.swift`, the very name #218's scaffold
would write. Rails has no such rule, because Ruby files are not compiled
into one module.

No other generated file needs this. Models and tests are flat directories,
the routes file already carries the namespace, and the namespace enum can
only meet a file named for a type that would clash anyway.

For what a name cannot prevent, every generator refuses a run that would
leave two `.swift` files with one basename under `app/`, naming both paths,
whatever `--skip` or `--force` says.

`cumulus g auth`'s own controllers (`admin/SessionsController.swift`, …)
keep their names; they are caught by the refusal if an app has a top-level
twin.

*Rejected:* only refusing. #218 would then start with a rename by hand, and
so would every app with a public and an admin controller for one resource.

### 2. `unique` on an optional field is a sparse unique index

`code:string?:unique` generates `Index(\.code, unique: true, sparse: true)`.
A required field keeps `Index(\.slug, unique: true)`.

`@Model` leaves a nil optional out of the document, and a plain unique
index treats every document without the field as the same key, so the
second record with no value was refused with "has already been taken" once
`db prepare` had run. Rails' unique index on a nullable column admits any
number of NULLs; a sparse index is the same promise. `.unique` already
skips nil (ADR 0030 §4), so the rule and the index now agree.

An optional field with `index`, and a `references` field, stay non-sparse.

### 3. `apply` assigns through `self`

`self.title = draft.title`, on every line. A field named `draft` is
ordinary, and without `self` it assigns to the parameter.

### 4. Model names the generated code cannot carry are usage errors

Refused, with the reason in the message:

- a name whose variable form is a Swift keyword (`Case`, `Class`) or a name
  the generated controller and pages already bind (`Req`, `Id`, `Errors`,
  `Context`, …);
- a name the generated app code spells as a type (`Request`, `Controller`,
  `Routes`, `Draft`, `Date`, …, and the namespace's own type), which the
  model would shadow.

Not refused: a name another module also exports (`Flag`, `File`, `Session`,
`Tag`). The generated tests write the model as `App.<Type>`, as the
generated `AuthTests` write `App.Session`, and name their record `record`,
so no model name meets a test local.

### 5. Quote a spec that ends in `?`

zsh expands `?` and stops with `no matches found` before `cumulus` runs.
The commands' help says so. ADR 0033's samples are unquoted; write
`'published_at:datetime?'`.

## Consequences

- The goldens and `GeneratorNames.controllerPath` change; an app scaffolded
  before this keeps building, with the old file name.
- #218's command is unchanged and no longer collides with
  `app/controllers/PostsController.swift`.
- No framework change, no new dependency.
```

Add to `docs/adr/README.md`'s index, after the 0033 line:

```markdown
- [0034 — Generators: controller file names, sparse unique indexes, refused model names](0034-generator-file-names-and-sparse-unique-indexes.md)
```

Before committing the ADR, check its two citations: `ADR 0030 §4` (the
`allow_nil` form of `.unique`; `ValidationRule.swift`'s doc comment cites
it) and the prose-swift path.

### Files to Touch (amendment)

- `docs/adr/0034-generator-file-names-and-sparse-unique-indexes.md` (new) —
  the text above.
- `docs/adr/README.md` — the index line.
- `Sources/cumulus/GeneratorNames.swift` — `controllerPath` gains the
  namespace prefix; `model(_:namespace:)` and `controller(_:)` refuse the
  names in item 4 through new `GeneratorNameError` cases (`keyword`,
  `reservedVariable`, `reservedType`), each with a message that names the
  input and the reason; the reserved sets as documented statics; a
  `namespaceWords` name (`super admin`) for item 2; the doc comment about
  the humanize pin corrected (nit 2).
- `Sources/cumulus/SharedTemplateFiles.swift` — the one-pass substitution
  (item 2, nit 1); update the doc comment.
- `Sources/cumulus/ScaffoldEmitter.swift` — `self.` in `apply` (item 3); in
  the two test emitters, `record` for the model variable and `App.<Type>`
  for the model type (item 4).
- `Sources/cumulus/ModelEmitter.swift` — `sparse: true` for an optional
  unique field (item 5); update `indexes`' doc comment.
- `Sources/cumulus/GeneratedFile.swift` — phase one also finds basename
  collisions (item 1) and blocked paths (nit 3), and throws before any
  write under every policy.
- `Sources/cumulus/AppGenerator.swift` — `GeneratorError.basenameTaken` (a
  list of path pairs) and `.pathBlocked` (a list of paths), with
  descriptions.
- `Sources/cumulus/GenerateModel.swift`, `GenerateScaffold.swift` — the zsh
  sentence in `discussion` (item 6); in `GenerateScaffold.steps`, the
  comment-aware `secrets.configure()` check (nit 4).
- `Sources/cumulus/ControllerEmitter.swift`, `GenerateController.swift` —
  only if either builds the controller path itself rather than through
  `GeneratorNames.controllerPath`; the review says both use it.
- `Tests/CumulusCLITests/Goldens/**` — regenerated with
  `CUMULUS_UPDATE_GOLDENS=1`: the three namespaced sets move their
  controller file and its `create` line in `stdout.txt`; every scaffold
  set's `+Draft.swift` gains `self.`; every scaffold set's two test files
  gain `record` and `App.`; a set with an optional unique field gains
  `sparse: true`. Review the diff by eye: no other line may change.
- `Tests/CumulusCLITests/GeneratorNamesTests.swift`,
  `GenerateScaffoldCommandTests.swift`, `GenerateModelCommandTests.swift`,
  `GenerateControllerCommandTests.swift`, `GeneratedFileWriterTests.swift` —
  the cases below.
- `.claude/skills/cumulus-conventions/SKILL.md` — the controller file name,
  the sparse index, the refused model names, quoted `?` examples.
- `docs/issues/m2/README.md` — no change: the boxes are already ticked and
  no follow-up issue is filed.

### Order of Operations (amendment)

A1. **ADR 0034 and the index line.** Check the two citations first.

A2. **Writer** (item 1's check, nit 3): `GeneratedFile.swift`,
    `GeneratorError`, `GeneratedFileWriterTests`.
    Check: `swift test --filter "GeneratedFileWriterTests|GenerateAuthCommandTests"`.

A3. **Names** (item 1's path, item 4's refusals, nit 2):
    `GeneratorNames.swift` and its tests.
    Check: `swift test --filter GeneratorNamesTests`.

A4. **Emitters** (items 2, 3, 4, 5; nits 1 and 4). Before regenerating the
    goldens, prove item 4's qualification in a scratch app (Risks in the
    plan above has the recipe): scaffold `Flag active:bool`, `Answer
    text:text`, `Form name:string` and `Page title:string --namespace admin`
    into one `cumulus new` app, apply the printed lines, then
    `swift build --build-tests` and run the tests against a database of
    their own. If `App.<Type>` fails for any of them, stop and report: the
    fallback is refusing those names, which ADR 0034 decision 4 would have
    to say instead.

A5. **Goldens.** `CUMULUS_UPDATE_GOLDENS=1 swift test --filter
    CumulusCLITests`, then read the whole golden diff.

A6. **Help text and SKILL.md** (item 6).

A7. **Gated build.** Add the `Page` scaffold (below).
    `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` with
    Mongo running.

A8. **Gate.** `bin/check`; the Linux container run from step 9 of the plan
    above, for `GenerateScaffoldCommandTests`. State both, and the gated
    result, in the PR body, with one line per review item saying what was
    done. Commit the agent memory in the same commit, staging explicit
    paths.

### Test Strategy (amendment)

`GeneratedFileWriterTests`:
- **"a planned Swift file whose basename another app file has is refused"**
  — plant `app/controllers/PostsController.swift`, plan
  `app/controllers/admin/PostsController.swift`: `basenameTaken` naming both
  paths under `.refuse`, `.skip` and `.force`; nothing written.
- **"two planned files with one basename are refused."**
- **"the same path is not a basename collision"** — a re-run is still
  `identical`.
- **"a non-Swift file, and a file outside app/, are not checked"** — two
  `index.html` pages in different view directories still write.
- **"a directory at a target path, or a file where a directory is needed,
  refuses before anything is written"** (nit 3).

`GeneratorNamesTests`:
- the controller path, with and without a namespace
  (`app/controllers/admin/AdminPostsController.swift`,
  `app/controllers/PostsController.swift`), and
  `back_office` → `app/controllers/back_office/BackOfficePostsController.swift`;
- parameterized refusals: `Case`, `Class`, `Import`, `Return`, `Default`,
  `Protocol`, `Extension` (keyword); `Req`, `Id`, `Errors`, `Context`
  (reserved variable); `Request`, `Draft`, `Date`, `Routes`, and `Admin`
  under `--namespace admin` (reserved type); each through
  `CumulusCLI.parseAsRoot(["g", "scaffold", name, "title"])` with exit code
  `.validationFailure` and the name in the message;
- accepted: `Flag`, `File`, `Session`, `Tag`, `Form`, `Page`, `Answer`,
  `Browser`;
- **"every type the emitters spell is reserved"**: emit the
  `scaffold-admin-stock-item` set, take each capitalized identifier that
  follows `: `, `-> `, `as `, `<` or starts a call in the app files (not
  the tests), drop the set's own generated names, and expect the rest to be
  in the reserved set. It is a tripwire for a type added to an emitter
  later, not a parser; keep it to one regex and say so in its comment.

`GenerateScaffoldCommandTests`:
- **"a namespaced scaffold does not reuse a controller file name the app
  has"** — `Page title:string --namespace admin` into a `cumulus new` app
  (which has `app/controllers/PagesController.swift`): exits 0, writes
  `app/controllers/admin/AdminPagesController.swift`, and no two `.swift`
  files under `app/` share a basename afterwards. This is the test that
  would have caught the blocker without a build.
- the existing `staff` case expects
  `app/controllers/staff/StaffShiftsController.swift`;
- **namespace enum, one pass**: `superadmin` →
  `/// The superadmin's controllers. Rails analogue: `module Superadmin`.`
  and `enum Superadmin {}`; `sysadmin` likewise; `super_admin` →
  `enum SuperAdmin {}` and "The super admin's controllers."; `admin` still
  equals AuthTemplate's bytes (the existing byte-for-byte test);
- **"a field named draft assigns through self"** — `Memo draft:bool
  body:text`: `Memo+Draft.swift` contains `self.draft = draft.draft` and
  `self.body = draft.body`, and no line matching `^\s+draft = `;
- **"generated tests name the model through the module"** — for `Flag
  active:bool`: both test files contain `App.Flag` and `record`, and no
  `Flag` that is not preceded by `App.`, part of a longer identifier, or
  inside a string literal;
- the secrets step is still printed when `configure.swift` holds only
  `// try app.cumulus.secrets.configure()` (nit 4);
- `--help` for `g scaffold` and `g model` contains the zsh sentence.

`GenerateModelCommandTests`, one parameterized case over the index line:

| Spec | Expected |
|---|---|
| `code:string?:unique` | `Index(\.code, unique: true, sparse: true)` |
| `slug:string:unique` | `Index(\.slug, unique: true)` |
| `owner:references?:unique` | `Index(\.ownerID, unique: true, sparse: true)` |
| `owner:references?` | `Index(\.ownerID)` |
| `code:string?:index` | `Index(\.code)` |

No new Mongo test for the sparse index: the ODM's own
`ValidationIntegrationTests` already proves that a sparse unique index
admits several documents without the field, and the generated app's test
database has no indexes (the review's point), so a generated test could
not show it.

`GenerateControllerCommandTests`: `Admin::Pages index` plans
`app/controllers/admin/AdminPagesController.swift`; `Reports show` (no
namespace) still plans `app/controllers/ReportsController.swift`.

**Gated nested build** (`generatedScaffoldBuildsAndItsTestsPass`): add
`g scaffold Page title:string --namespace admin` to the generators it runs,
with its printed lines applied. The fresh app already has
`PagesController.swift`, so before this amendment the nested build fails at
`filename "PagesController.swift" used twice`; and `Page` is one of the
names whose test local collided, so its suites compiling and passing
(`Admin pages`, `Admin pages forms`, asserted by name beside the existing
ones) proves items 1 and 4 in a real build on both toolchains.

**Existing tests that change, and why that is not a regression:** the
goldens and the `staff` controller path, for the reasons above; nothing in
`GenerateAuthCommandTests` (AuthTemplate is untouched and has no basename
collision in a `cumulus new` app — if the new writer check trips there, it
has found a real fault: stop and report).

### Non-Goals (amendment)

- Renaming AuthTemplate's controllers, or anything else `g auth` writes.
- Renaming files in an app scaffolded before this change, or detecting the
  old name.
- A list of names exported by Vapor, VaporTesting, Testing or CumulusCore.
  Qualifying the tests replaces it.
- Qualifying the model in generated app code (controllers, routes,
  templates): a template cannot write `App.Post`, and the app module's own
  type already wins there.
- Validating field names against anything new, or `g controller` action
  names; the review found no fault in either.
- Sparse for non-unique indexes.
- Editing ADR 0033, including its unquoted samples.
- A shell-specific check or a custom error for an unquoted `?`; the shell
  fails before the CLI runs.
- A real agreement test for the humanize rule (nit 2).

### Risks (amendment)

- **`App.<Type>` is unprobed for these names.** It rests on `App.Session`
  in the generated `AuthTests`. Step A4's scratch build is the proof and
  has a named fallback. It assumes the app module is `App`, as every
  generated test file's `@testable import App` already does.
- **The reserved-type list is written by inspection.** The tripwire test
  catches a type added later, not one missed now; a missed one fails as a
  compile error in the generated app, which is where it failed before.
- **The basename check is new behaviour for `g auth`.** It scans every
  `.swift` file under `app/`. It must compare relative paths after the same
  normalization the writer uses, or a re-run would report a file as its own
  twin.
- **Golden churn hides mistakes.** Nearly every scaffold golden changes.
  Read the diff file by file; the only expected kinds of change are the
  four listed under Files to Touch.
- **Apps scaffolded from faf4894** (none known outside review scratch
  directories) keep the old controller file name; a re-run writes a second
  controller file beside it, and the new basename check does not see it
  (different basenames, same type), so the compiler reports the duplicate
  type. Acceptable: the branch is unmerged.

### Complexity Assessment (amendment)

**Medium.** Each fix is a few lines, but they touch names, the writer and
both test emitters at once, regenerate most goldens, need a scratch build
to confirm the qualification, and add a short ADR.

## Amendment 2 (PR #248 round-2 review, 2026-12-07)

The round-2 review
(`/private/tmp/claude-502/s/011353705137/scratchpad/review-248-r2.md`, of the
branch at d79dc7c) found no blocker, one should-fix item and two nits. The
user approved fixing the should-fix item and the first nit before the PR is
marked ready. Nothing here was built or run; the lists below come from
reading the two template trees with a regex and are for the implementer to
confirm.

### What each fix means

1. **The reserved-type list covers the files `cumulus new` and `g auth`
   write.** A model shadows a framework type for every file in the app
   module, not only the files the scaffold emits. `g scaffold Response title`
   exits 0 and then `HealthController.swift` stops compiling (observed by
   the review); `Environment` breaks `Entrypoint.swift`.
   - **The rule:** reserve every type name that a `.swift` file under
     `Sources/cumulus/AppTemplate/app/` or `Sources/cumulus/AuthTemplate/app/`
     spells unqualified and that the template trees do not themselves
     declare.
   - **Found by reading, to add** (none is reserved today):
     `Response`, `Environment`, `Root`, `FileMiddleware`, `RouteDefinition`,
     `RouteContent`, `Importmap`, `LoggingSystem`, `Embedded` (AppTemplate);
     `Resource`, `Abort`, `BeforeFilter`, `SecureToken`, `WriteContext`,
     `AsyncPasswordHasher`, `Regex`, `Substring`, `ClosedRange`,
     `TimeInterval`, `Unicode` (AuthTemplate). The implementer completes the
     list from the widened tripwire's first run and from reading both
     trees; anything the regex reports that is not a type (a capitalized
     word inside a string literal) goes in a small, commented exclusion set
     in the test, not in the reserved list.
   - **The templates' own declarations are not reserved**: `Note`, `Author`,
     `HealthController`, `PagesController`, `Entrypoint`, `User`, `Session`,
     `Current`, `RequireAuthentication`, the admin controllers. Whether one
     of them clashes depends on whether the app still has the file (the
     sample `Note` says "rename it, change it, or delete it"). A model named
     `Note`, `User` or `Session` plans the same path as the existing file,
     so the writer's ordinary refusal reports it; that is already tested
     and the review confirmed it. `Routes` and `Admin` stay refused as they
     are today.
   - **Only `app/` is scanned, not the templates' `Tests/`.** A type a test
     file spells (`Issue`, `Data`, `Set`, `Suite`) is a different fault: an
     ambiguity in a test file, not a shadowed type in the app module.
     Reserving those would refuse ordinary names (`Issue`), and `Data`,
     `Result`, `Task` and `URL` built and passed in the review. They stay
     accepted.
   - **Must stay accepted** (the review built each): `Item`, `Entry`,
     `Event`, `Task`, `Tag`, `Record`, `Field`, `Order`, `Job`, `Config`,
     `Category`, `Child`, `Html`, `Title`, `Result`, `Data`, `URL`, and by
     name `Note` and `User`. None is in the additions above.

2. **The plural variable is checked too.** The index page binds
   `lowerFirst(plural)` (`@for i in is`). `GeneratorNames.model` refuses a
   name whose plural variable is a Swift keyword or one of
   `reservedVariables`, as it does for the singular: `I` (`is`), `A`
   (`as`). One side effect, wanted: `Error` is now refused, because its
   plural variable is `errors`; the review listed it as shadowing
   `Swift.Error`. `g controller` has no variable and is unchanged.
   - The two messages say "calls one record '…'", which is false for a
     plural. Reword both to cover either form: "'I' cannot name a model:
     the generated code would name a variable 'is', which is a Swift
     keyword" and "…a variable 'errors', a name the generated controller
     and pages already use".

### ADR Coverage (amendment 2)

**No new ADR, and no line of ADR 0034 is now wrong.** Decision 4 refuses "a
name whose variable form is a Swift keyword … or a name the generated
controller and pages already bind" and "a name the generated app code
spells as a type". The plural is a variable form; the files `cumulus new`
and `g auth` write are generated app code. The list growing is
implementation. Its "Not refused" examples (`Flag`, `File`, `Session`,
`Tag`) still hold.

### Files to Touch (amendment 2)

- `Sources/cumulus/GeneratorNames.swift` — `reservedTypes` gains the names
  above under a new comment group ("what `cumulus new` and `g auth` write");
  its doc comment says so and names the widened test; `model(_:namespace:)`
  checks `lowerFirst(pluralize(singular))` after the singular; the two
  `GeneratorNameError` descriptions reworded.
- `Tests/CumulusCLITests/GeneratorNamesTests.swift` — the cases below.
- `.claude/skills/cumulus-conventions/SKILL.md` — one clause: the refused
  type names include those the `cumulus new` and `g auth` files spell.
- `docs/issues/m2/README.md` — a box for the follow-up issue (Non-Goals).

No golden changes: no accepted name's output changes.

### Order of Operations (amendment 2)

B1. Widen the tripwire test first and run it: it must fail, listing at
    least `Response`, `Environment`, `Root`, `FileMiddleware`, `Resource`
    and `Abort`. Sort what it lists into types (reserve) and non-types
    (exclude in the test, each with a comment).
B2. Add the names; add the plural check and reword the messages.
    Check: `swift test --filter "GeneratorNamesTests|GenerateScaffoldCommandTests|GenerateModelCommandTests|GenerateControllerCommandTests"`.
B3. In a scratch `cumulus new` app, confirm by hand that
    `cumulus g scaffold Response title` and `… Environment title` now exit
    64 and write nothing, and that `… Item title` still writes.
B4. SKILL.md; file the follow-up issue and add its box.
B5. `bin/check`. The gated nested build is not needed again: no emitter
    and no template changes. Say so in the PR body, with one line per
    round-2 item.

### Test Strategy (amendment 2)

`GeneratorNamesTests`:
- **"every type the app and auth templates spell is reserved"** — beside
  `everyEmittedTypeIsReserved`, sharing its scan as a helper. For every
  `.swift` file under `AppGenerator.templateRoot()/app` and
  `AuthGenerator.templateRoot()/app`, with comment lines dropped: take each
  capitalized identifier after `: `, `-> `, `as `, `some `, `any `, `<`,
  `[` or `@`, or before `(` or `.`. Subtract the trees' own declarations
  (every name after `struct`, `enum`, `class`, `actor`, `protocol` or
  `typealias` in the same files, nested ones included), the compiled page
  and layout types (`TemplateTypeName.derive` over each tree's
  `app/views/**`), and the commented exclusion set. Expect the rest to be
  in `reservedTypes`. Also expect the scan to contain `Response` and
  `Abort`, so an empty scan cannot pass. The existing emitter test keeps
  its narrower regex; its expectations do not change.
- **refused**, parameterized through `CumulusCLI.parseAsRoot(["g",
  "scaffold", name, "title"])`, exit code `.validationFailure`, the name in
  the message: `Response`, `Environment`, `Root`, `FileMiddleware`,
  `Resource`, `Abort`; and `g controller Response index` likewise.
- **plural variable**: `I` and `A` are refused with the plural variable
  (`is`, `as`) and "keyword" in the message; `Error` is refused with
  `errors` in the message; the message does not contain "one record".
- **still accepted**, one parameterized case over the review's list:
  `Item`, `Entry`, `Event`, `Task`, `Tag`, `Record`, `Field`, `Order`,
  `Job`, `Config`, `Category`, `Child`, `Html`, `Title`, `Result`, `Data`,
  `URL`, `Note`, `User`, `Flag`, `File`, `Session`. This pins the fence the
  round-2 review walked.

Existing tests that change: none in behaviour. A test that asserts the old
"calls one record" wording, if any, takes the new wording.

### Non-Goals (amendment 2)

- **The `Author` clash.** A fresh app's sample `Note.swift` also declares
  `struct Author`, so `g scaffold Author name` writes a second `Author` and
  the writer cannot see it (different basename). The compiler reports it
  as a redeclaration naming both files. It is AppTemplate's sample, not
  this PR. A follow-up is warranted but small: file a `kind:gap`,
  `area:cli`, low-complexity issue to move `Author` into
  `app/models/Author.swift` in AppTemplate, so the ordinary existing-file
  refusal covers it, and add its box under #213 in
  `docs/issues/m2/README.md`. Do not reserve `Author` here.
- Reserving types that only the templates' test files spell (`Issue`,
  `Data`, `Set`); see item 1.
- Reserving `Error` by name. It is refused through its plural variable; a
  list of standard-library names is not added.
- Scanning the developer's own app for types at run time. The lists are
  static.
- Checking `g controller` names for variables, or action names.
- Basenames that differ only by case, which the review left unchecked.
- A new ADR, or any edit to ADR 0033 or 0034.
- Re-running the gated nested build or the Linux container run.

### Risks (amendment 2)

- **The additions were found with a regex, not a build.** Only `Response`
  and `Environment` were observed failing. A name reserved needlessly
  costs a usage error on an unlikely model name; none of the additions is
  an ordinary one.
- **The widened scan will report non-types** (capitalized words in string
  literals, enum cases written with a leading type). Keep the exclusion
  set short and commented; if it grows past a handful, narrow the regex
  instead.
- **A later edit to either template** that spells a new framework type now
  fails this test until the name is reserved. That is the point of the
  tripwire, but the failure message must say what to do: reserve the name,
  or exclude it with a reason.
