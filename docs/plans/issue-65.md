# Issue #65: Prove the #sourceLocation line claim for an empty @else if, and state the column caveat

## Understanding

`@else if { y }` — an `@else if` whose condition is empty — is accepted by
the template compiler on purpose (#35, PR #63): the clause begins with `if`,
so ADR 0002 hands the missing condition to swiftc through `#sourceLocation`.
Codegen emits, for the arm (`TemplateCodegen.swift:827-830`):

```
#sourceLocation(file: "posts/show.html", line: 5)
        } else if  {
#sourceLocation()
```

The #35 review (`docs/reviews/issue-35-pr-63.md`, Should Fix 2) verified the
argument but found it *asserted*: no test hands that generated Swift to
swiftc, and `TemplateNode.swift:77-82` says the empty condition is "the
Swift compiler's to reject at the template line" without saying that only
the **line** is the template's — the **column** swiftc reports is the
generated statement's. The issue asks for three things and nothing more:

1. Reword the `ElseBranch` doc comment so it states the line/column split.
2. Add an `@else if { }` negative to `SourceLocationTests` that runs the
   generated Swift through `swiftc` and requires the error at the template's
   `file:line:`, the way every other case in that suite proves its claim.
3. Audit the repo for other places that state the remapping without the
   column caveat and correct them in the same pass.

**Probed, not predicted.** A scratch package (path dependency on
`CumulusTemplates`) compiled the template

```
@template(post: Post)
@if post.title.isEmpty {
  x
}
@else if {
  y
}
```

as `posts/show.html` with zero template diagnostics, and `swiftc -typecheck`
against the suite's stub `CumulusView` + `Post` model reported, on **both**
Apple Swift 6.4 (local) and Swift 6.2.4 (`swift:6.2-noble` container):

```
posts/show.html:5:16: error: missing condition in 'if' statement
```

Line 5 is the template's `@else if {` line (the `@if` is on line 2, so the
arm's own pragma — not the `@if`'s — is what is proved). Column 16 is the
`if` inside the generated `        } else if  {`; in the template the `if`
sits at column 7. That is the caveat, demonstrated. The single-line spelling
`@if … { x } @else if { y }` reports `posts/show.html:2:16:` — same message,
same generated column — and is not the shape to pin, because line 2 is also
the `@if`'s line and would not distinguish the arm's pragma from its parent's.

**Audit result** (grep of `docs/adr`, `docs/PRD.md`, `CLAUDE.md`,
`.claude/skills`, `Sources`, `Tests/**/README.md` for `#sourceLocation` /
"template line" / "point at"):

| Site | Says | Verdict |
|---|---|---|
| `Sources/CumulusTemplates/TemplateNode.swift:77-82` | "reject at the template line" | **fix** (the issue's target) |
| `Sources/CumulusTemplates/SourcePosition.swift:6-7` | "Cumulus additionally needs the column because generated Swift is mapped back with `#sourceLocation`" | **fix** — false as written: `#sourceLocation(file:line:)` takes no column and remaps none; the column serves the template compiler's own `Diagnostic` renderer (#8), not the pragma |
| `Sources/CumulusTemplates/Lexer.swift:347` | "`#sourceLocation` — which positions the statement at the `{` —" | **fix** — "positions … at the `{`" reads as a point; the pragma puts the statement on the `{`'s *line* |
| `Sources/CumulusTemplates/TemplateCodegen.swift:145-153` | "the **line** … is exactly the template line, while the **column** is the column within the generated statement … never padded" | already correct — this is the canonical statement; the fixes above should point at it |
| `Sources/CumulusTemplates/Parser.swift:368-373` (`elseIfCondition`) | "reported at the template line by swiftc" | accurate (line-only); leave |
| `Parser.swift:8-12`, `ParseError.swift:8-11`, `LexError.swift:4-7`, `CodegenError.swift:14-16`, `Token.swift:50-52`, `TemplateNode.swift:12-15,29-32`, `SwiftSourceScanner.swift:11-12` | "at the template line" / "mapped back to template lines" | accurate (line-only); leave |
| `Tests/CumulusTemplatesTests/Goldens/README.md:71-73,131-136` | "reported at the `.html` line … proved by `SourceLocationTests`" | accurate; leave |
| `docs/adr/0002…:18`, `docs/adr/0004…:108`, `docs/PRD.md:125` | "errors point at template lines" / "the `.html` line" | accurate and ADRs are not edited for nits (`docs/adr/README.md`); leave |
| `.claude/skills/cumulus-conventions/SKILL.md:146-148,169-172` | "on the template's header line", `posts.show.html:2:` | accurate (line-only); leave |
| `docs/plans/issue-8.md:60-67` | "the template's line, the generated statement's column" | already states the caveat; leave |

Three files change, all comments; one test is added; one checklist box is
ticked. No behaviour changes.

## Milestone

M0 (PRD §5, "template compiler + view runtime"). Prose need: every Prose
view ported under `/port` is compiled to Swift and its expression errors are
reported through `#sourceLocation` (#8). The promise an app developer is
given — "the error points at your `.html`" — must be stated with its real
limit before the port leans on it. This is the one documented claim about
`#sourceLocation` that no test pins; the issue is filed from the #35 review
and has a box in `docs/issues/m0/README.md` (line 134).

## ADR Coverage

No new API surface. ADR 0002 (control flow is literal Swift; generated code
carries `#sourceLocation`) is the decision being *proved*, not changed; ADR
0002 says "lines" and is accurate as written. Nothing here needs
`/design-api`.

## Files to Touch

- `Sources/CumulusTemplates/TemplateNode.swift` — rewrite the last sentence
  of the `ElseBranch` doc comment (lines 77-82) so it says the empty
  condition is swiftc's to reject, that the reported *line* is the
  template's and the *column* is the generated statement's, and points at
  `TemplateCodegen`'s "What `#sourceLocation` can and cannot do" section and
  `SourceLocationTests` as the proof.
- `Sources/CumulusTemplates/SourcePosition.swift` — correct lines 6-7: the
  column is kept for the template compiler's own diagnostics (`Diagnostic`,
  #8); `#sourceLocation` remaps only the line.
- `Sources/CumulusTemplates/Lexer.swift` — reword line 347 of
  `trimKeepingLeadingNewlines`'s doc comment: the pragma puts the statement
  on the `{`'s line (not "positions the statement at the `{`").
- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — add one
  `@Test` under a new `// MARK: Control flow (#35)` section that compiles
  the multi-line empty-`@else if` template and calls `expectTypeError(in:
  reportedAt: "posts/show.html:5:", naming: "missing condition in 'if'
  statement")`, with a doc comment quoting the probed diagnostic and
  explaining why line 5 (not the `@if`'s line 2) is what proves the arm's
  own pragma, and that the `:16:` column is the generated line's.
- `docs/issues/m0/README.md` — tick the `#65` box (line 134).

## Order of Operations

1. **Add the test first** (`SourceLocationTests.swift`), so step 2's
   wording is written against a green proof. Place it after the CRLF test
   (line 63) and before `// MARK: Components (#7)`, as
   `// MARK: Control flow (#35)`. Shape:

   ```swift
   /// `@else if { … }` with no condition is left for swiftc (#35, ADR 0002).
   /// The arm sits on line 5, three lines below its `@if`, so this proves the
   /// arm's own pragma: swiftc reports `posts/show.html:5:16: error: missing
   /// condition in 'if' statement`. The line is the template's; the column
   /// (16) is the `if` inside the generated `} else if  {`, not the template's
   /// column 7 — the limitation every expression error carries
   /// (`TemplateCodegen`, "What `#sourceLocation` can and cannot do").
   @Test(
       "an empty @else if condition is reported at the arm's template line",
       .enabled(if: swiftcRuns, "swiftc is not available")
   )
   func emptyElseIfConditionIsReportedAtTheArmsLine() throws {
       try Self.expectTypeError(
           in: "@template(post: Post)\n@if post.title.isEmpty {\n  x\n}\n@else if {\n  y\n}",
           reportedAt: "posts/show.html:5:",
           naming: "missing condition in 'if' statement"
       )
   }
   ```

   `expectTypeError` already requires the template itself to compile
   (`#require(result.swift)`), a non-zero swiftc exit, and a diagnostic line
   beginning `posts/show.html:5:` whose `error:` text contains the substring.
   No helper changes. Run
   `swift test --filter SourceLocationTests` — the new case must pass on
   macOS; the substring was probed identical on Swift 6.2.4 (Linux).

2. **Reword `TemplateNode.swift:77-82`.** Keep the first part of the
   paragraph (the `@else foo` refusal rationale) intact; replace only the
   final sentence about the empty condition. Target sense (wrap at the
   file's existing 80-column comment width; lint limit is 110):

   > An `@else if` with an empty condition does reach here, as
   > `.elseIf(condition: "")`, and is the Swift compiler's to reject — where
   > an expression-level fault belongs (ADR 0002). Its error lands on the
   > template's *line* (the arm's own pragma); the *column* is the generated
   > `} else if  {`'s, as for every template expression error
   > (`TemplateCodegen`, "What `#sourceLocation` can and cannot do").
   > `SourceLocationTests` proves the line with `swiftc`.

3. **Correct `SourcePosition.swift:6-7`.** Replace "Cumulus additionally
   needs the column because generated Swift is mapped back with
   `#sourceLocation`" with the true reason: the column is for the template
   compiler's own diagnostics (`Diagnostic` renders `file:line:column` and a
   caret, #8); `#sourceLocation` carries only the line, so swiftc's column
   is always the generated statement's.

4. **Reword `Lexer.swift:347`.** "`#sourceLocation` — which positions the
   statement at the `{` —" becomes "`#sourceLocation` — which puts the
   statement on the `{`'s line —". Nothing else in that comment changes; the
   claim it makes (expression reported on the line it is written on) is
   already proved by `typeErrorOnALaterLineReportsThatLine`.

5. **Tick `docs/issues/m0/README.md:134`** (`- [ ] #65` → `- [x] #65`).

6. `swift format lint --strict --recursive Sources Tests Plugins`, then
   `bin/check`; state the result in the PR body. Nothing in the generator
   changes, so the `CUMULUS_GENERATOR_BUILD=1` run is not required.

## Test Strategy

- **`SourceLocationTests` / `emptyElseIfConditionIsReportedAtTheArmsLine`**
  (new, Swift Testing, `.enabled(if: swiftcRuns)` so it skips cleanly where
  no `swiftc` is on `PATH`, like every case in the suite). It is the
  issue's proof: real generated Swift, real `swiftc -typecheck`, real
  diagnostic parsed for `posts/show.html:5:` + `error:` + the message. It
  is a *line* proof by construction — the helper matches `file:line:` and
  deliberately not the column, which is what the caveat says cannot be
  promised.
- **Existing tests unchanged.** `ParserTests` already pins that
  `"@if a { x } @else if { y }"` parses to `.elseIf(condition: "")` (#35
  plan, step "two negatives in the same test"); that pin stays and this
  issue does not duplicate it.
- **No golden changes.** No fixture's `expected.*` moves: comments and a
  test are the whole diff. A non-compiling `@else if { }` golden must not
  be added — the compiled corpus (`Tests/CumulusViewTests/CompiledGoldens/`)
  builds every `expected.swift`, so a fixture whose Swift fails to compile
  breaks that target; this is exactly why swiftc negatives live in
  `SourceLocationTests` (`Goldens/README.md:131-136`).
- **Linux.** The message substring was probed under `swift:6.2-noble`
  (Swift 6.2.4) and matches 6.4 byte for byte; if a future toolchain
  rewords it, the failure is a stale substring, not a remap regression —
  the doc comment on the test should say so, so the fix is obvious.

## Non-Goals

- **Do not change whether `@else if { }` is accepted** — no
  `ParseError`/`LexError` case, no golden `diagnostic-*` fixture. #35 settled
  this and the issue's Out of scope forbids it.
- **Do not attempt column remapping** (padding the generated statement so
  the `if` lands at the template's column, or any pragma trick). The codegen
  contract says statements are never padded; `#sourceLocation` has no
  column parameter. This is a capability question with no M0 pull.
- **Do not pin the column (`:16:`) in the test.** It is a property of
  codegen's indentation, not of the claim under test; pinning it would make
  an indentation change look like a remap regression. The doc comment
  mentions it; the assertion does not.
- **Do not edit ADR 0002, ADR 0004, `docs/PRD.md` or the conventions
  skill.** Each says "line" and is accurate; ADR nits are declined per
  `docs/adr/README.md`.
- **Do not touch `Parser.swift:373`** ("reported at the template line by
  swiftc") — it is a line claim and true. If an implementer wants a
  cross-reference there, one parenthetical "(line, not column — see
  `ElseBranch`)" is the ceiling; a rewrite is not.
- **Do not refactor `expectTypeError`** to expose the column, add a
  "reported-column differs from template column" assertion, or generalise
  the helper. The existing signature is enough.
- **Do not add the caveat to every one of the ten line-only comments**
  listed as "accurate; leave" in Understanding. They say "line", which is
  the truth; sprinkling the caveat everywhere is noise, and
  `TemplateCodegen`'s section is the single canonical statement to link.

## Risks

- **Toolchain message drift.** The substring `missing condition in 'if'
  statement` is pinned on 6.2.4 and 6.4. Older toolchains (pre-6.x C++
  parser) worded it differently, but the package requires tools 6.2, so
  none of those can run the suite. If the wording ever changes, the test
  fails loudly with the full stderr in its message (the helper prints it)
  and the fix is the substring.
- **swiftc absent** → the case skips, like the rest of the suite; `bin/check`
  on a developer machine always has swiftc, so the proof does run in the
  gate.
- **Comment wrapping under lint.** `swift format lint --strict` runs over
  `Sources` and `Tests`; keep rewrapped comment lines under 110 columns and
  match the surrounding 80-column style so the diff is only the changed
  sentences.
- **Adjacent-plan overlap.** #66 (`TemplateProp.isOptional`) and #68
  (golden check mode) are open in the same area but touch different files;
  no merge conflict expected.

## Complexity Assessment

low — three comment edits, one test added to an existing suite using its
existing helper, one checklist tick; the diagnostic it must match was probed
on both supported toolchains and is identical.
