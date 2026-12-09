# Issue #268: Gap: `g scaffold` prints secrets.configure() but not the SECRET_KEY_BASE step

Planned against master `d1eb00a` (PR #266 merged as `c6805d1`), on branch
`issue-268-scaffold-secret-key-base-step`.

## Understanding

`cumulus g scaffold` prints a step to add `try app.cumulus.secrets.configure()`
when `app/config/configure.swift` has no such call outside a `//` comment
(`GenerateScaffold.steps`, `Sources/cumulus/GenerateScaffold.swift:118-140`).
Once that call is in `configure`, every environment except development and
testing refuses to boot without `SECRET_KEY_BASE` (ADR 0029 decision 1). The
scaffold says nothing about that value, so an app whose first non-GET routes
come from `g scaffold` works locally and then fails at boot in its production
container.

`g auth` had the same gap. PR #266 fixed it there with two constants in
`Sources/cumulus/AuthGenerator.swift`:

- `AuthGenerator.composeSecretLine` (line 144): the `compose.yaml` line.
- `AuthGenerator.secretHint` (line 150): the whole printed step. It embeds
  `composeSecretLine`.

`AuthGenerator.instructions` prints `secretHint` as its own numbered step,
directly after the `configure.swift` step and before `db prepare`.

The fix: `GenerateScaffold.steps` appends `AuthGenerator.secretHint` directly
after its secrets step, inside the same `if !configured` branch. Both
generators then print the same string from one constant, and one condition
governs both scaffold steps.

Facts checked in the code, which the plan relies on:

- **The constant stays where it is.** `GenerateScaffold.steps` already reads
  `AuthGenerator.testingProductLine` (line 137), so reading
  `AuthGenerator.secretHint` follows an existing pattern. No move, no rename,
  no second copy.
- **After `g auth`, the scaffold already skips its secrets step.**
  `AuthGenerator.configureSnippet` contains the line
  `try app.cumulus.secrets.configure()`. The comment line above it
  (`// Signed cookies, … reads SECRET_KEY_BASE.`) does not contain
  `secrets.configure()`, so it does not affect the check either way. The
  generator-build test already asserts this skip
  (`GenerateScaffoldCommandTests.swift:571-577`). Putting the new step in the
  same branch skips it too.
- **`secretHint` reads correctly for a scaffold.** It names no generator. It
  says "add this line (uncomment it if it is already there)", which is true
  for an app with no `compose.yaml` line and for one made by a current
  `cumulus new`, whose template carries the line commented out
  (`Sources/cumulus/AppTemplate/compose.yaml:16-21`). That template comment
  already names both generators ("cumulus g auth and g scaffold ask for it"),
  so it needs no edit.
- **Three goldens change.** `matchesTheGoldens` builds its steps from the
  stock `cumulus new` `configure.swift`, which has no secrets call. So all
  three `stdout.txt` goldens print the secrets step today and will print the
  new step.

Printed order after the change, for a fresh app:

1. routes
2. models
3. `secrets.configure()`
4. `SECRET_KEY_BASE` (`AuthGenerator.secretHint`)
5. `db prepare`
6. the CumulusTesting line, only when `Package.swift` lacks it

This matches `g auth`'s order (configure lines, then the hint, then
`db prepare`).

**One discrepancy with the task brief.** The brief says
`docs/issues/m2/README.md` has no #268 line. It has one, unticked, at line 129,
nested under #246:

```
    - [ ] #268 — Gap: `g scaffold` prints secrets.configure() but not the SECRET_KEY_BASE step (found planning #246)
```

The build ticks that line. It does not add a second one. No other ledger line
changes.

## Milestone

M2 (admin and auth). The Prose need: the port's admin CRUD comes from
`cumulus g scaffold` (#218 ran it for posts), and the M2 app is deployed with
the generated `compose.yaml`. An app that takes its first non-GET routes from
the scaffold must be told what its production container needs to boot. The
issue is a follow-up of #246, under #216 in the M2 ledger.

## ADR Coverage

No new API surface. The change is printed text from a generator.

- ADR 0029 decision 1 already requires it: "`openssl rand -hex 64` makes one.
  The boot error and the generator's printed steps both say so."
- ADR 0029 decision 5 and ADR 0033 cover printing steps instead of editing
  files.

ADR 0033's sample transcript (lines 282-299) shows four steps and will not
show the new one. Do not edit it: accepted ADRs are not edited, and #266 made
the same change to `g auth` without an ADR record. Say in the PR body that the
scaffold now prints one more step than ADR 0033's sample, under ADR 0029
decision 1.

## Files to Touch

- `Sources/cumulus/GenerateScaffold.swift` — in `steps`, append
  `AuthGenerator.secretHint` right after the secrets step, inside the existing
  `if !configured` branch. Update the `///` on `steps` to name the
  `SECRET_KEY_BASE` step and say it is printed with the secrets step. Update
  the type's header comment (lines 10-11) if it lists the printed lines.
- `Sources/cumulus/AuthGenerator.swift` — doc comment only, on `secretHint`:
  say `cumulus g scaffold` prints it too, so a later edit to the text is made
  knowing both readers. No change to the string.
- `Tests/CumulusCLITests/GenerateScaffoldCommandTests.swift` — pin both cases
  (see Test Strategy): `printedSteps`, `commentedSecretsStillPrintTheStep`, and
  the assertion inside the generator-build test's `configure.swift` edit
  (lines 571-577).
- `Tests/CumulusCLITests/Goldens/scaffold-gadget/stdout.txt` — the new step 4;
  `db prepare` becomes step 5.
- `Tests/CumulusCLITests/Goldens/scaffold-admin-post/stdout.txt` — same.
- `Tests/CumulusCLITests/Goldens/scaffold-admin-stock-item/stdout.txt` — same.
- `.claude/skills/cumulus-conventions/SKILL.md` — the scaffold bullet (about
  lines 646-648) says "the secrets call when `configure` lacks it, and
  `db prepare`". Add the `SECRET_KEY_BASE` step, worded as the `g auth` bullet
  words it (about line 590: "the `SECRET_KEY_BASE` step (the `compose.yaml`
  line and `.env`)"), and say both are printed only when `configure` lacks the
  call.
- `docs/issues/m2/README.md` — tick the existing #268 line (line 129). No
  other line changes.

Not touched: `Sources/cumulus/AppTemplate/compose.yaml`,
`Sources/cumulus/AppTemplate/.env.example`, `GenerateAuthCommandTests.swift`,
`NewCommandTests.swift`, any ADR.

## Order of Operations

1. **Tests first.** Edit `GenerateScaffoldCommandTests.swift` as in Test
   Strategy. Run `swift test --filter CumulusCLITests`. Expect
   `printedSteps` and `commentedSecretsStillPrintTheStep` to fail; the
   goldens still pass at this point.
2. **The change.** In `GenerateScaffold.steps`, inside `if !configured`,
   after the existing `steps.append(…secretsSnippet)`, add
   `steps.append(AuthGenerator.secretHint)`. Update the doc comments named
   above. Run `swift format --in-place` on the file; do not hand-align.
3. **Goldens.** Edit the three `stdout.txt` files by hand. In each, the tail
   after step 3 becomes exactly this (the file ends with one blank line, as
   now; the `SECRET_KEY_BASE:` line has six leading spaces):

   ```text
   3. In app/config/configure.swift, before `try app.cumulus.routes(Routes.self)`, add:

       try app.cumulus.secrets.configure()

   4. Outside development and testing the app refuses to boot without SECRET_KEY_BASE (at least 32 bytes).
   In compose.yaml, under the app service's environment:, add this line (uncomment it if it is already there):

         SECRET_KEY_BASE: ${SECRET_KEY_BASE:?set SECRET_KEY_BASE (openssl rand -hex 64)}

   Then set SECRET_KEY_BASE in the environment, or in the .env beside compose.yaml. `openssl rand -hex 64` makes one.

   5. Create the indexes: swift run App db prepare

   ```

   The fenced block above is indented three spaces by this list; strip that
   indent. The authority is the string, not this transcript: if a golden
   disagrees after the edit, read the first differing line the test reports
   and fix the golden to match `AuthGenerator.secretHint`. Do not change the
   constant to match a golden.

   An alternative to hand-editing is
   `CUMULUS_UPDATE_GOLDENS=1 swift test --filter "matchesTheGoldens"`, then
   `git diff --stat`: exactly the three `stdout.txt` files may differ. Never
   run the update variable without the filter; other suites read it too.
4. **Verify the suite.** `swift test --filter CumulusCLITests` passes.
5. **Docs.** Edit the SKILL.md scaffold bullet. Tick line 129 of
   `docs/issues/m2/README.md`.
6. **Gates.** `bin/check` (with `CUMULUS_UPDATE_GOLDENS` unset; the gate
   refuses it). Then `CUMULUS_GENERATOR_BUILD=1 swift test --filter
   CumulusCLITests`, required because the CLI generator changed. Put both
   results in the PR body.

## Test Strategy

All in `Tests/CumulusCLITests/GenerateScaffoldCommandTests.swift`, suite
`"cumulus g scaffold"`, Swift Testing. No Mongo, no new suite, no new file.
Every pin compares against `AuthGenerator.secretHint` itself, never a copied
literal: that is what proves "one shared constant". The text of the constant
is already pinned in `GenerateAuthCommandTests.printsTheLinesToAdd`.

- **`printedSteps`** (line 269). Rename its display string to cover the new
  step, for example "prints the routes group; the secrets, SECRET_KEY_BASE
  and CumulusTesting steps only when missing".
  - Fresh `configure`: `fresh.count == 5` (was 4);
    `fresh[2].contains(GenerateScaffold.secretsSnippet)`;
    `fresh[3] == AuthGenerator.secretHint` (whole-string equality);
    `fresh[4] == GenerateModel.prepareStep` (was index 3).
  - `configure` with the call: `withSecrets.count == 3` stays; keep the
    `secrets.configure()` absence check; add
    `!withSecrets.contains(AuthGenerator.secretHint)` and
    `!withSecrets.contains { $0.contains("SECRET_KEY_BASE") }`. The second
    catches a reworded copy that the first would miss.
  - The `older` case (CumulusTesting line last) is unchanged.
- **`commentedSecretsStillPrintTheStep`** (line 249). Add
  `#expect(steps.contains(AuthGenerator.secretHint))`: a commented-out call
  counts as missing for both steps. Widen the display string to match.
- **Generator-build test** (the `configure.swift` edit closure, lines
  571-577; runs only under `CUMULUS_GENERATOR_BUILD=1`). After `g auth`'s
  `configureSnippet` is spliced in, also expect that the steps do not contain
  `AuthGenerator.secretHint`. This is the "g auth ran first" case against a
  real generated `configure.swift`. Update the comment above it.
- **Goldens.** The three `stdout.txt` files change by one added step and one
  renumbered step. This is not a regression: the goldens record the output for
  a stock `configure.swift`, which lacks the call, and the new step is the
  feature. No generated source file golden changes; if any other golden file
  differs, something else was touched.

Mutants the pins must kill (check each by reading, or by a temporary edit
that is reverted):

| Mutant | Killed by |
| --- | --- |
| The hint is appended outside `if !configured` | `withSecrets.count == 3`; the two absence checks; the build-test check |
| The hint is appended before the secrets step, or after `db prepare` | `fresh[2]`, `fresh[3]`, `fresh[4]` by index |
| A second copy of the text in `GenerateScaffold`, later edited | `fresh[3] == AuthGenerator.secretHint` |
| The hint is glued onto the secrets step's string instead of being its own step | `fresh.count == 5`; the goldens |
| The step is not added | `fresh.count == 5`; the goldens |

Existing tests that must stay green without edits: `GenerateAuthCommandTests`
(the constant is unchanged), `NewCommandTests` (templates unchanged),
`GenerateModelCommandTests` and `GenerateControllerCommandTests` (they do not
call `GenerateScaffold.steps`).

## Non-Goals

- **Do not change `AuthGenerator.secretHint` or `composeSecretLine`.** Not the
  wording, not the indentation. `GenerateAuthCommandTests` and
  `NewCommandTests` pin them, and the acceptance criterion is "the same text
  `g auth` prints".
- **Do not move the constants** to a shared type or file (a
  `GeneratorSteps`, `SharedTemplateFiles`, and so on). Reading
  `AuthGenerator.secretHint` from the scaffold is the smallest change and has
  a precedent in `testingProductLine`. If a third generator ever prints it,
  file a follow-up then.
- **Do not merge the two scaffold steps into one**, and do not make
  `g auth` skip its hint when `configure` already has the call. `g auth`'s
  steps are unconditional today and stay so.
- **Do not print the step from `g model` or `g controller`.** Neither prints
  a secrets step. `g controller` can generate non-GET actions, so it may have
  the same gap; that is a separate question, not part of this issue. Mention
  it in the PR body; file an issue only if the reviewer agrees it is real.
- **Do not edit `compose.yaml`, `.env.example` or any existing app file from
  the generator.** Generators print; they edit nothing (ADR 0029 decision 5).
  Do not make the step conditional on reading `compose.yaml` or `.env`.
- **Do not touch the `cumulus new` template.** Its `compose.yaml` comment
  already names `g scaffold`, and the line must stay commented out (a live
  `${SECRET_KEY_BASE:?…}` fails every compose command, and `bin/check-docker`
  runs the generated file with no extra variables).
- **Do not change how "configured" is detected** (the line scan for
  `secrets.configure()` outside a `//` comment). Block comments, a call split
  across lines, or a call in another file are known limits of the existing
  check and out of scope.
- **Do not edit ADR 0033 or ADR 0029**, and do not write a new ADR.
- **Do not regenerate or edit prose-swift.** The port is never regenerated.

## Risks

- **Golden whitespace.** `secretHint` is a multi-line string whose
  continuation lines are not indented under the step number, has two blank
  lines inside it, and joins its last two source lines with `\`. A hand-edited
  golden can be off by a space or a line break. The test reports the first
  differing line; fix the golden, not the constant.
- **`CUMULUS_UPDATE_GOLDENS` reach.** Unfiltered, it rewrites every golden set
  in the repo that honours it. Use the filter, check `git diff --stat`, and
  unset it before `bin/check`.
- **Index-based pins.** `printedSteps` uses positions. Any other in-flight
  branch that adds a scaffold step will conflict here; resolve by position,
  keeping the hint directly after the secrets step.
- **The nested build is slow** (about 4 minutes for the scaffold suite, about
  3 each for `g auth` and `cumulus new`). It needs MongoDB on localhost for the
  generated app's tests, as today. Nothing in this change alters generated
  files, so a failure there is unlikely to come from this issue; check master
  before debugging.
- **GitHub Actions is disabled**, so `bin/check` and the generator build are
  the only gates. No platform-specific code is added (a string appended to an
  array), so no container probe is needed.

## Complexity Assessment

low — one appended array element reusing an existing constant, three golden
tails, assertions in three existing tests, and two doc lines.

## Amendment 1 (PR #282 review)

Source: `docs/reviews/pr-282.md`, Non-blocking findings 2 and 3. The user asked
for both to be fixed before merge. This amendment plans those two and nothing
else: the review's nits are not in scope, and finding 1 (the PR-body note) is
already resolved.

This amendment **replaces one Non-Goal above**: "Do not change how
'configured' is detected". That bullet is withdrawn. Every other Non-Goal
stands.

### NB2: the scan counts a commented-out call as the call

Today (`Sources/cumulus/GenerateScaffold.swift:126-129`) a line counts unless
it *starts* with `//`. So these in `configure.swift` hide both printed steps:

- `/* try app.cumulus.secrets.configure() */`
- a multi-line `/* … */` block with the call on a line of its own
- `let x = 1 // secrets.configure() later`

**Fix.** Match `secrets.configure()` only in code. Add two small static
functions to `GenerateScaffold` (internal, so `@testable` tests reach them),
both pure string functions with no new import:

- `swiftCode(_ source: String) -> String` — the source with comments and
  string-literal contents removed.
- `callsSecretsConfigure(_ configure: String) -> Bool` —
  `swiftCode(configure).contains("secrets.configure()")`. `steps` calls this
  in place of the line scan.

`swiftCode` is one pass over `source.unicodeScalars` with three pieces of
state: in a line comment, block-comment depth, in a string.

| State | Rule |
| --- | --- |
| Line comment | Drop everything up to the newline. Keep the newline (`\n` or `\r`). |
| Block comment (depth > 0) | `/*` adds one to the depth and `*/` takes one off: Swift block comments nest. Drop everything. When the depth returns to 0, emit one space, so the text on either side does not join into a match. |
| String | `\` skips the next scalar. `"` ends the string. Drop the contents; keep the two `"` delimiters. |
| Code | `"` starts a string. `//` starts a line comment. `/*` starts a block comment. Anything else is kept. |

**String literals: decided, they are tracked and their contents dropped.**
Two reasons. A mention inside a string (`print("call secrets.configure()
later")`) is not a call. And without string tracking, a `//` or `/*` inside a
string (`"mongodb://host"`, `"public/*"`) would start a comment that hides a
real call after it.

This design was probed before planning: a scratch build of the scanner
described above (Swift 6 mode, warnings as errors, macOS 6.4) gave these
results, which are also the test table.

| `configure` contains | Counts as the call? |
| --- | --- |
| `    try app.cumulus.secrets.configure()` | yes |
| `    // try app.cumulus.secrets.configure()` | no |
| `    /* try app.cumulus.secrets.configure() */` | no |
| `/*`, the call on its own line, `*/`, then other code | no |
| `    let x = 1 // secrets.configure() later` | no |
| `/* a /* b */ try app.cumulus.secrets.configure() */` (nested) | no |
| `    print("call secrets.configure() later")` | no |
| the call inside a `"""` multi-line string | no |
| `/* note */ try app.cumulus.secrets.configure()` | yes |
| the call followed by `// signed cookies` | yes |
| a closed multi-line block comment, then the call | yes |
| `let u = "mongodb://h"; try app.cumulus.secrets.configure()` | yes |
| `let g = "public/*"`, then the call on the next line | yes |
| `let q = "a\"b // c"`, then the call on the next line | yes |
| a closed `"""` string, then the call | yes |
| CRLF line endings, a `//` line, then the call | yes |
| the stock `cumulus new` `configure.swift` | no |
| the stock file with `AuthGenerator.configureSnippet` spliced in | yes |

**Known limits, to state in the `///` and leave alone.** The scanner is not a
Swift lexer, and the CLI must not link swift-syntax (ADR 0013 limits it to the
macros target). It can misread: a raw string whose body ends in a backslash
(`#"…\"#`), a lone `"` inside a `"""` string, and a bare regex literal
containing `"` or `//`. It also still does not see a call split across lines
or made in another file. None of these is likely in `configure.swift`. Do not
grow the scanner to cover them.

**Is the helper shared? No, and `g auth` does not change.** A grep of
`Sources/cumulus` finds one scan of this kind, the one being replaced.
`AuthGenerator.instructions` prints its secrets lines and the hint
unconditionally and reads no `configure.swift`. So the helper lives in
`GenerateScaffold.swift`, and `g auth`'s output is byte-identical before and
after. The two `manifest.contains("CumulusTesting")` checks (scaffold and
auth) are a different scan over `Package.swift`, which a commented-out line
can fool in the same way. Nobody has reported it and its cost is a build error
that names the missing module, not a failed production boot. Leave both alone;
mention it in the PR body.

**Size.** About 35 lines of scanner plus the one-line predicate. That is in
proportion: after #268 a false "configured" suppresses the only warning about
a production boot failure. A full lexer or a swift-syntax parse would be out
of proportion and is not planned.

**Doc comments.** In `GenerateScaffold.swift`, the `///` on `steps`
(lines 114-119) says "outside a `//` comment". Change it to say the two steps
are printed only when `configure` does not call `secrets.configure()` in
code — comments and string literals do not count — and point at
`callsSecretsConfigure`. Give `swiftCode` a `///` that states the four rules
and the known limits. Check the type's header comment and
`.claude/skills/cumulus-conventions/SKILL.md` (the scaffold bullet near line
648) for a "`//` comment" wording and align it if present; if the bullet only
says "when `configure` lacks it", leave it.

### NB3: nothing tests that `run()` hands the real `configure.swift` to `steps`

`run()` (`GenerateScaffold.swift:46-59`) reads the two files and prints.
`GeneratorTestSupport.runCommand` runs a command in process but does not
capture what it prints, and no test in the suite redirects standard output
(doing so with `dup2` would race with other tests running in parallel). So
the fix needs a small seam, with no change in behaviour:

- Move everything in `run()` except the `print` into an instance method that
  returns the text, for example `func report() throws -> String`: resolve the
  app directory, parse, write the files, read `configure.swift` and
  `Package.swift`, build the steps, return `GeneratedFileWriter.report(…)`.
- `run()` becomes `print(try report(), terminator: "")`.

`AuthGenerator.report(outcomes:manifest:)` is the precedent for a generator
method that returns its printed text. The name is the implementer's choice;
keep it an instance method on the parsed command so the test goes through
argument parsing and `--directory`, as the real run does.

### Files to touch

- `Sources/cumulus/GenerateScaffold.swift` — `swiftCode`,
  `callsSecretsConfigure`, `steps` uses the predicate, the `report()` seam,
  the doc comments.
- `Tests/CumulusCLITests/GenerateScaffoldCommandTests.swift` — the new tests
  below.
- `.claude/skills/cumulus-conventions/SKILL.md` — only if it says "`//`
  comment"; see above.

Not touched: `AuthGenerator.swift`, `GenerateAuthCommandTests.swift`, the
goldens (the stock `configure.swift` still lacks the call, so all three
`stdout.txt` files stay as they are — a golden diff means something is
wrong), the ledger (#268 is already ticked), any ADR,
`docs/reviews/pr-282.md`.

### Order of operations

1. Write the tests below. Run `swift test --filter CumulusCLITests`: the
   block-comment, multi-line block, trailing-comment and string cases fail;
   the `report()` test does not compile yet.
2. Add `swiftCode` and `callsSecretsConfigure`; switch `steps` to the
   predicate; update the doc comments. The comment-case tests pass.
3. Add the `report()` seam and make `run()` print it. The wiring test passes.
4. Mutant check for the wiring test: temporarily pass `configure: ""` inside
   `report()`, confirm the test fails on the "call present" half, and revert.
5. `swift format --in-place` on the two files, then the gates:
   - `bin/check`
   - `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` (the CLI
     generator changed)

   State both results in the PR body, with a line saying `g auth`'s output is
   unchanged and the `CumulusTesting` scan was left as it is.

### Test strategy

All in suite `"cumulus g scaffold"`, Swift Testing, no Mongo, no nested build.

- **A parameterised test over the table above**, for example
  `secretsCallIsFoundOnlyInCode(source:expected:)`, asserting
  `GenerateScaffold.callsSecretsConfigure(source) == expected`. It must
  include, as separate named arguments, the three cases the review asked
  for — single-line block comment, multi-line block comment, trailing `//`
  comment — plus the nested block, the string mention, and every "yes" row.
  The "yes" rows matter as much as the "no" rows: they are what stops a
  scanner that strips too much (which would print the steps for an app that
  has the call).
- **Step-level pins for the three review cases**, extending or sitting beside
  `commentedSecretsStillPrintTheStep`: build `configure` from
  `GeneratorTestSupport.configureSource()` with the commented text spliced
  before `try app.cumulus.routes(Routes.self)`, call `GenerateScaffold.steps`,
  and expect both `GenerateScaffold.secretsSnippet` and
  `AuthGenerator.secretHint` among the steps. One case each for
  `/* … */`, the multi-line block, and the trailing comment. This pins that
  `steps` uses the predicate, which the predicate-only test does not.
- **The existing `//` test and `printedSteps` stay green unchanged.** So do
  the three goldens and the generator-build assertion that `g auth`'s lines
  suppress both steps.
- **The wiring test**, for example `theCommandReadsTheAppsConfigure`: inside
  `GeneratorTestSupport.withApp { app in … }`,
  1. parse `["Widget", "name:string", "--directory", app.path]` with the
     suite's `command(_:)` helper and call `report()`. Expect the text to
     contain `"3. In app/config/configure.swift, before"`,
     `"\n4. " + AuthGenerator.secretHint + "\n"` and
     `"5. " + GenerateModel.prepareStep`;
  2. rewrite the app's `app/config/configure.swift`, replacing
     `"    try app.cumulus.routes(Routes.self)"` with
     `GenerateScaffold.secretsSnippet + "\n"` plus that line (`#require` that
     the anchor is there first);
  3. parse `["Gizmo", "name:string", "--directory", app.path]` and call
     `report()`. Expect no `SECRET_KEY_BASE`, no `secrets.configure()`, and
     `"3. " + GenerateModel.prepareStep`.

  Step 3 is the half that kills the `configure: ""` mutant. The numbered
  `db prepare` pins also kill a `manifest: ""` mutant, because the fresh
  app's `Package.swift` names CumulusTesting and an empty manifest would add
  a further step — add `!text.contains("CumulusTesting")` to make that
  explicit. A second scaffold in one app is fine: the shared
  `form_errors.html` is `identical`, as the reviewer's binary probe showed.

Mutants the new pins must kill:

| Mutant | Killed by |
| --- | --- |
| `report()` passes `configure: ""` | wiring test, step 3 |
| `report()` passes `manifest: ""` | wiring test, the CumulusTesting check |
| `steps` keeps the old line scan | the three step-level pins |
| Block comments not stripped, or not nested | block, multi-line and nested rows |
| `//` only recognised at line start | trailing-comment row |
| Strings not tracked | string-mention row; `"mongodb://h"; …` and `"public/*"` rows |
| Scanner strips everything after the first comment | the "yes" rows after a closed comment |

### Non-goals for this amendment

- No swift-syntax, no regex-based lexer, no handling of raw strings or regex
  literals beyond the stated limits.
- No change to `g auth`, to `AuthGenerator.secretHint`, or to the
  `CumulusTesting` manifest scan.
- No capture of standard output in tests, and no test that runs the built
  binary.
- The review's nits (hint indentation, the implied assertion, the doubled
  `steps` call in the build test) are not part of this amendment.

### Risks

- `swift format lint --strict` on a hand-written state machine: run the
  formatter, do not hand-align. If the function trips a length or complexity
  rule, split the block-comment branch into a helper rather than suppressing.
- Linux: the scanner uses only `String.unicodeScalars`, so nothing is
  platform-specific; no container probe is needed. `\r\n` is one `Character`
  in Swift, which is why the pass is over scalars, not characters — keep it
  that way.
- The seam moves file writes into `report()`. `validate()` still runs first
  under ArgumentParser, and the test must go through `parseAsRoot` (the
  `command(_:)` helper does) so the same validation happens.

Complexity stays **low**: one file of source, one of tests, no output change
for any app whose `configure.swift` has the call in code or not at all.
