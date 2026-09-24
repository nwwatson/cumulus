# M0 expansion — ledger

Produced by `/expand-milestone M0 draft` on 2026-09-08. Not an issue draft:
files with a YAML `title:` header in this directory are drafts; this file is
the ledger `file` mode applies to the issues that already exist.

## Already filed (skip — no duplicates)

Every seed on epic #17's checklist was filed before this run as #2–#15. The
epic is already expanded; this run adds four gaps and repairs the filed set.
Proposed `complexity:` per the rubric in `.claude/commands/expand-milestone.md`
(apply with `gh issue edit <n> --add-label`):

| #  | Title (short)                       | complexity | needs-adr | depends on            | Why this size |
|----|-------------------------------------|------------|-----------|-----------------------|---------------|
| 9  | Golden-file harness                 | medium     |           | —                     | test infra, clear shape; medium+templates still routes to opus |
| 2  | Lexer: complete token set           | high       |           | —                     | brace tracking inside Swift literals/comments/closures; every golden depends on it |
| 3  | Parser and AST                      | high       |           | #2                    | compiler core |
| 14 | CumulusView render runtime          | high       |           | —                     | owns the escape overload set — security-adjacent per rubric |
| 4  | Codegen: Template struct per .html  | high       |           | #3, #9, #14           | codegen + `#sourceLocation`; establishes the golden corpus |
| 5  | Escaping policy / SafeHTML          | high       |           | #4, #14               | XSS boundary |
| 8  | Diagnostics                         | high       |           | #3, #4, #9            | cross-cutting compiler change; message text is the product |
| 6  | Layouts                             | high       | **yes**   | #4, draft 02          | slot declaration syntax not in ADR 0002 |
| 7  | Components with typed props         | high       | **yes**   | #4, draft 02          | children slot syntax not in ADR 0002 |
| 10 | Build-tool plugin, incremental      | high       |           | #4, #8                | "inner loop dies" risk; needs a new compiler executable target in Package.swift |
| 11 | CumulusFixtures                     | medium     |           | #10, #6, #7           | new target on established patterns |
| 12 | `cumulus new`                       | medium     |           | #10, #11              | many files, clear shape — borderline; bump to high if the planner disagrees |
| 13 | `cumulus dev`                       | high       |           | #12                   | process supervision + cross-platform file watching with no new dependency (DispatchSource/inotify) — concurrency |
| 15 | Chore: toolchain, golden CI, tidy   | low        |           | #9, draft 01          | |

`needs-adr` is currently missing from #6 and #7; draft 02 is the design
issue that produces ADR 0004 and unblocks them. #14's `RenderContext` is
app-facing in principle (`{ context.csrfTokenField }`) but M0 needs nothing
from it, so no ADR yet — the growth-policy criterion in #14 is the fence.

## Repairs `file` mode must make to the filed issues

**1. Cross-references are off by one throughout.** The bodies were drafted
assuming numbering started at #1 and were filed starting at #2. Left as-is,
`/implement-issue` planners will read the wrong dependency.

| Issue | Text as filed                                   | Should read |
|-------|-------------------------------------------------|-------------|
| #2    | "issue #7 depends on this"                      | #8 |
| #3    | "token stream from #1"; "codegen (#3)"          | #2; #4 |
| #4    | "(see #4)"; "corpus that #4–#6 extend"; "Layouts (#5), components (#6), the build plugin that invokes this (#9)" | #5; #5–#7; #6, #7, #10 |
| #8    | "emission (from #3)"; "throw site from #1 and #2" | #4; #2 and #3 |
| #9    | "gates #3–#6"; "used by #7"                     | #4–#7; #8 |
| #10   | "parseable form (#7)"; "`CumulusFixtures` target (#10)" | #8; #11 |
| #14   | "codegen (#3–#6)"; "paired with #4"             | #4–#7; #5 |
| #15   | "once #8 lands"                                 | #9 |

#5, #6, #7, #11, #12, #13 reference no issue numbers and need no change.

**2. Heading casing.** All fourteen bodies (and
`.github/ISSUE_TEMPLATE/task.md`) use `## Acceptance criteria`;
`/implement-issue` preflight step 4 checks for `## Acceptance Criteria`.
Normalise the bodies and the template to the capitalised form in the same
pass — the command is the enforcement point, so it wins.

**3. Labels.** Add the `complexity:` label from the table to each of #2–#15
and `needs-adr` to #6 and #7. The three `complexity:*` labels were created
by this run.

**4. Notes to fold into bodies (small, worth a line each):**
- #5 / #14: `HTMLBuffer.raw(_ html: String)` is currently `public`. Under
  the "SafeHTML is the only raw path" policy it should be internal or
  `@_spi`, with only `raw(SafeHTML)` public; otherwise hand-written
  component Swift can bypass escaping.
- #10: the plugin needs a compiler *executable* target
  (`cumulus-template-compiler`, depending only on `CumulusTemplates`)
  declared as its dependency — Package.swift has none today.
- #12: CumulusAssets (importmap pinning, digesting, Tailwind watch) is M1
  per PRD §5; `cumulus new` in M0 ships the config files and vendored JS
  only, and must not pull the pipeline forward.

## New drafts in this directory

| File | Title | complexity | area | kind | needs-adr | depends on |
|------|-------|------------|------|------|-----------|------------|
| 01-ci-default-branch.md | CI triggers on `main`, default branch is `master` (zero runs ever) | low | ci | chore | | — |
| 02-slot-syntax-design.md | Design: slot syntax for layout body and component children (ADR 0004) | high | templates, view | api-design | **yes** | — |
| 03-build-cost-baseline.md | Risk: build-plugin cost — inner-loop rebuild-time baseline | low | ci | risk | | #10, #11 |
| 04-m0-demo-script.md | M0 demo script | low | docs | chore | | 01, #12, #13 |

## Progress — suggested order of work

Tick a box in the same PR that closes the issue (see CLAUDE.md → Workflow).
Order is the dependency order; 01 unblocks the merge gate for everything.

- [x] #24 — CI triggers on `main`, default branch is `master` (draft 01)
- [x] #25 — Design: slot syntax, ADR 0004 (draft 02, via `/design-api`)
- [x] #9 — Golden-file harness
- [x] #2 — Lexer: complete token set
- [x] #3 — Parser and AST
- [x] #14 — CumulusView render runtime
- [x] #4 — Codegen: Template struct per .html
- [x] #5 — Escaping policy / SafeHTML
- [x] #8 — Diagnostics
- [x] #6 — Layouts
- [x] #7 — Components with typed props
- [x] #10 — Build-tool plugin, incremental
- [x] #11 — CumulusFixtures (grown in place from #10's seed: a model, a
  controller, a layout, a page and component, a README growth rule, and a
  boot test; the layout originally used a `Layouts.swift` glue file
  bridging `LayoutsPublic` to `Layouts.Public` per the #11 plan's
  interpretation (b); #47 removed it)
- [x] #26 — Risk: build-plugin cost baseline (draft 03)
- [x] #12 — `cumulus new`
- [x] #13 — `cumulus dev`
- [x] #15 — Chore: toolchain, golden CI, tidy
- [x] #27 — M0 demo script (draft 04)
- [x] Run the demo end to end
- [x] Tick epic #17
- [x] Expand M1 (`/expand-milestone M1`, filed as #101–#127 on 2026-09-24)

### Follow-ups filed during M0

- [x] #35 — Template diagnostics: name the real fault, not a missing brace (from #3 review; pairs with #8)
- [x] #36 — Golden harness: what update mode blesses when a later stage fails (from #3)
- [x] #38 — Follow-ups from the CumulusView render runtime review (from #14)
- [x] #43 — Reserve the prop names generated code uses: `buffer`, `context`, `render`, `self` (from #6; before #7)
- [x] #47 — Type-name rule for `layouts/`: emit `Layouts.<Name>` per ADR 0004 (from #7; before #10)
- [x] #50 — Controllers and the render bridge (needs-adr; from #11; before #12)
- [x] #52 — Rendered: render straight into the response ByteBuffer (from #50; pulled by a render benchmark: String bridge ≈30% of render)
- [x] #54 — cumulus new: typed errors for bad --path and file destinations, two-way tree test (from #12 review)
- [x] #56 — Centralise the safe subprocess wait: `waitUntilExit()` hangs on Linux (from #13)
- [x] #57 — Hand `cumulus dev`'s output contract and first build numbers to #27 / #26 (from #13; before #27)
- [x] #59 — Bench: the Linux rebuild baseline is measured under uncontrolled conditions (from #26 review; may resolve when CI is re-enabled)
- [x] #60 — Chore: tidy the rebuild bench's cosmetic loose ends (from #26 reviews; six declined items)
- [x] #82 — Chore: bench-rebuild header quotes the superseded Linux warm-up figures (from #81 review)
- [x] #62 — Package.swift: warnings-as-errors now that tools 6.2 allows it (from #15; deferred Non-Goal)
- [x] #64 — Template diagnostics: a closing tag that matches nothing blames the open component (from #35 review; AC3 shape on a neighbouring input)
- [x] #65 — Prove the `#sourceLocation` line claim for an empty `@else if`, state the column caveat (from #35 review)
- [x] #66 — `TemplateProp.isOptional`: `(User?)` is missing from the enumerated miss list (from #35 round-2 review)
- [x] #68 — Golden harness: check mode should refuse a stage file beside a rejected fixture (from #36 review)
- [x] #71 — ADR: where `@children` is refused, and the prop names generated templates reserve (extends 0004; from #6 and #43)
- [x] #90 — `SourceLocationTests`: pin that swiftc refuses a keyword-named prop (`self`) on the template's header line (from #71)
- [x] #91 — `@children` after disagreeing `@switch` arms: name it in the skill and pin it (from #71)
- [x] #95 — Placement diagnostics say `@if` arm only, and `CodegenComponentTests` has no `@switch` join pin (from #91)
- [x] #74 — Goldens: move component companions under components/ and drop the Models.swift aliases (from #47; the last naming glue)
- [x] #84 — cumulus new: flat tree when the checkout lives under /private/tmp (from #62 probing)

#29 (named slots / `yield :head`) is an M1 gap and is tracked there, not here.

## Filed — 2026-09-08 (`/expand-milestone M0 file`)

| Draft | Issue |
|---|---|
| 01-ci-default-branch | #24 |
| 02-slot-syntax-design | #25 (needs-adr → `/design-api`) |
| 03-build-cost-baseline | #26 |
| 04-m0-demo-script | #27 |

Repairs applied to #2–#15: heading normalised to `## Acceptance Criteria`,
cross-references corrected per the table above, `complexity:` labels added,
`needs-adr` added to #6 and #7, `## Blocked By` sections added, notes appended
to #5, #10, #12, #14. Epic #17 lists #24–#27. Re-running `file` must not
re-create these.
