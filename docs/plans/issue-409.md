# Issue #409: Review: extend the html5lib sanitizer oracle to the comment preset (follow-up to #393)

## Understanding

`tools/review/sanitizer-oracle/` is a review-time tool. `oracleDump` (a
test in `SanitizerPropertyTests` that does nothing unless
`CUMULUS_SANITIZER_ORACLE_OUT` is set) writes sanitizer outputs as JSON
lines, and `oracle.py` parses each one with html5lib and checks what a
browser would build against an allowlist typed out again in Python. Today
both halves know only the rich-text preset. The issue asks for the same
check for `HTMLSanitizer.comment` (ADR 0065), a checked-in baseline for it,
and the two docs brought up to date.

Decisions this plan makes (the issue leaves them open):

1. **Preset selection: a `--preset` flag on `oracle.py`**, values
   `rich-text` (the default) and `comment`. The existing command line keeps
   working unchanged and prints the same thing.
2. **One dump test, two files.** `oracleDump` keeps writing
   `sanitizer.jsonl` exactly as now and also writes
   `sanitizer-comment.jsonl` into the same directory. The name is not
   `comment.jsonl`, so nobody confuses it with the corpus fixture.
3. **What the comment dump holds**, in this order, each sanitized with
   `HTMLSanitizer.comment`:
   - the 42 entries of `CorpusEntry.comment` (`comment.jsonl`),
   - the 624 entries of `CorpusEntry.all`,
   - 20,000 inputs `HostileInput.make(i)` (the rich-text fragment list),
   - 20,000 inputs `HostileInput.make(i, from: HostileInput.commentFragments)`.

   That is the input set of the `generatedComment` and `corpus` property
   tests. Expected line count: 42 + 624 + 20,000 + 20,000 = **40,666**.
   (#408's reviewer parsed 60,666 lines from a scratch generator that is
   not in the repo; this plan does not try to reproduce that number.)
4. **Second baseline file: `baseline-comment.txt`**, beside `baseline.txt`.
5. **The link pair is checked on the parsed tree**: every `a` element must
   have `rel` equal to `nofollow noopener` and `target` equal to `_blank`,
   exactly. A missing attribute is a finding. `rel` or `target` on any
   other element is a finding.

Facts found while planning that the implementer needs:

- The planner did **not** run the oracle. No `.build/oracle-venv` exists in
  this worktree or in the main checkout, and `html5lib` is not importable
  from the system `python3` (3.14.0). Every count below marked "expected"
  is arithmetic from the fixtures, not a measured result.
- `baseline.txt` says 622 corpus entries (`parsed=20622`). The corpus now
  has 624 (`CorpusEntry.expectedCounts` sums to 624), so a rich-text run
  today should print `parsed=20624`. `baseline.txt` records the run at the
  commit that added the tool and stays as it is (see Non-Goals).
- `bin/check` lints `Sources Tests Plugins` only. `tools/` is not linted
  and nothing under `Sources/`, `Tests/` or `Plugins/` reads it.

## Milestone

M4. The pulling need is Prose's comment flow (#399): a visitor's Markdown,
rendered by swift-markdown's `HTMLFormatter` (which passes raw HTML through
and does not escape `href`), cleaned by `HTMLSanitizer.comment` on every
render. The preset is the only filter there, so its independent parser
check should exist before comments go public.

## ADR Coverage

No new API surface. Nothing under `Sources/` changes. The grammar the
oracle checks is ADR 0065 decisions 2–4 (which extend ADR 0031); the tool
itself follows the precedent of `tools/review/html5-oracle/` and needs no
ADR. No dependency is added to `Package.swift`: html5lib lives in a
throwaway venv under `.build/`.

## Files to Touch

- `Tests/CumulusViewTests/Sanitizer/SanitizerPropertyTests.swift` — `oracleDump` also writes `sanitizer-comment.jsonl` (the 40,666 lines above); its doc comment names both files. Still returns at once without the env var.
- `tools/review/sanitizer-oracle/oracle.py` — add `--preset rich-text|comment`, a second grammar table typed from ADR 0065, the link-pair check, and a `links-checked=N` line for the comment preset.
- `tools/review/sanitizer-oracle/baseline-comment.txt` — new; the recorded comment-preset run.
- `tools/review/sanitizer-oracle/README.md` — how to run each preset, what the comment preset checks, hand-written lines that prove the new checks fire, the second baseline, and what to do with a finding.
- `docs/security/html-sanitizer-audit.md` — remove the "### Not run" subsection under "The comment preset"; add the comment-preset counts to the html5lib bullet in "Independent checks".
- `docs/issues/m4/README.md` — tick the `#409` box (line 183), in the same PR.

Not touched: anything under `Sources/`, `CanonicalGrammarChecker.swift`,
the corpus files, `baseline.txt`, `Package.swift`, `bin/check`, ADRs.

## Order of Operations

1. **Swift dump.** In `oracleDump`, keep the env-var guard as the first
   statement and keep the `sanitizer.jsonl` block's inputs, sanitizer and
   output byte-identical. Add a second block (or a small private static
   helper taking inputs, a sanitizer and a file name, used by both) that
   writes `directory + "/sanitizer-comment.jsonl"` with the four input
   groups from Understanding item 3, sanitized with `HTMLSanitizer.comment`,
   same line shape (`{"input":…,"output":…}`, `.sortedKeys`, one per line,
   trailing newline). Update the `///` comment to name both files. Do not
   add a second env var or a second test. Run `swift format` on the file.
   Verify: `swift test --filter "SanitizerPropertyTests/oracleDump"`
   without the env var passes and `git status --porcelain` is empty of new
   files; with the env var, `wc -l` gives 20,624 for `sanitizer.jsonl` and
   40,666 for `sanitizer-comment.jsonl`.

2. **`oracle.py`.** Keep it standard-library plus html5lib, runnable with
   `python3 -I`.
   - Parse arguments with `argparse`: one positional path and
     `--preset {rich-text,comment}`, default `rich-text`.
   - Leave the rich-text tables (`KEPT`, `GLOBAL`, `PER_ELEMENT`, schemes,
     `EMBED`, `HEADING_ID`) as they are. Add the comment grammar as its own
     literals, typed from ADR 0065 and **not** derived from the rich-text
     sets or from any Swift file:
     - elements (15): `p strong em a code pre ul ol li blockquote br h1 h2 h3 del`
     - attributes on any kept element: `title`
     - on `a` only: `href`, plus `rel` and `target`
     - link schemes: `http https mailto tel` (or no scheme)
     - no `iframe`, no `img`, no `id`, no `cite`
   - Pass the chosen grammar into `check`. Under `comment`, after the
     attribute loop, for every element whose tag is `a`: if
     `attrib.get("rel") != "nofollow noopener"` report
     `rel <repr of value> on <a>`; if `attrib.get("target") != "_blank"`
     report `target <repr of value> on <a>`. Absent attributes report
     `None`. Count each `a` checked.
   - The iframe rules (`EMBED`, "iframe without src") and the heading `id`
     rule apply to `rich-text` only; under `comment` an `iframe` is simply
     an element outside the list.
   - Under `comment`, print `links-checked=N` on the line before the
     result. The result line stays `parsed=N outputs-with-findings=M` and
     stays last for both presets. Under `rich-text` the output must be
     exactly what the script prints today.
   - Update the module docstring and usage line.
   - html5lib keeps the first of a repeated attribute, as a browser does,
     so the oracle cannot see a duplicate `rel`; that is
     `CanonicalGrammarChecker`'s job and needs no code here.

3. **Ask before installing.** The venv needs
   `python3 -m venv .build/oracle-venv` and
   `.build/oracle-venv/bin/pip install html5lib==1.1`, which downloads from
   PyPI. **Stop and get the user's explicit yes before running either
   command.** If the answer is no, stop the issue there and report: the
   baseline and the audit counts cannot be written without a real run, and
   they must not be estimated.

4. **Prove the new checks can fire.** Write the lines below to a scratch
   file outside the repo (one JSON object per line, `"input":""`), run
   `oracle.py --preset comment` on it, and confirm every line but the
   control is reported. Record the actual messages in the PR body.

   | `output` | Expected finding under `--preset comment` |
   |---|---|
   | `<p><a rel="nofollow noopener" target="_blank" href="/x" title="t">x</a></p>` | none (control) |
   | `<a href="/x">x</a>` | `rel None on <a>` and `target None on <a>` |
   | `<a rel="nofollow" target="_blank">x</a>` | `rel 'nofollow' on <a>` |
   | `<a rel="nofollow noopener" target="_self">x</a>` | `target '_self' on <a>` |
   | `<p rel="nofollow noopener">x</p>` | `attribute rel on <p>` |
   | `<h4>x</h4>` | `element <h4>` |
   | `<p class="x">x</p>` | `attribute class on <p>` |
   | `<a rel="nofollow noopener" target="_blank" href=" java&#9;script:x">x</a>` | `href scheme 'javascript' on <a>` |
   | `<img src="/x">` | `element <img>` |

   Expected last lines: `links-checked=5`, `parsed=9 outputs-with-findings=8`.
   Then two cross-checks that the flag selects a grammar: the `<h4>` line
   alone under the default preset reports nothing, and the control line
   alone under the default preset reports `attribute rel on <a>`. Also run
   the existing README line
   (`<a href=" java&#9;script:x">x</a>`) under the default preset and
   confirm it still reports `href scheme 'javascript' on <a>`.

5. **Run both presets on the real dumps.**
   ```sh
   CUMULUS_SANITIZER_ORACLE_OUT=$PWD/.build/sanitizer-oracle \
     swift test --filter "SanitizerPropertyTests/oracleDump"
   .build/oracle-venv/bin/python3 -I tools/review/sanitizer-oracle/oracle.py \
     .build/sanitizer-oracle/sanitizer.jsonl
   .build/oracle-venv/bin/python3 -I tools/review/sanitizer-oracle/oracle.py \
     --preset comment .build/sanitizer-oracle/sanitizer-comment.jsonl
   ```
   Expected: `parsed=20624 outputs-with-findings=0` for rich-text (the
   refactor did not change it), and `parsed=40666 outputs-with-findings=0`
   for comment with a `links-checked` figure in the thousands (the property
   test measured the pair in 7,953 of the 40,000 generated outputs, so a
   figure near zero means the check is vacuous: stop and find out why).

   **If either run reports a finding: stop.** Do not edit the sanitizer,
   the corpus, any `expected`, `CanonicalGrammarChecker` or the oracle's
   grammar to make it pass. Report the `HIT` lines to the user; the finding
   becomes its own issue (the issue's Out of scope), and whether this PR
   lands with a non-zero baseline is the user's call. First rule out a
   mistake in the Python tables by re-reading them against ADR 0065.

6. **`baseline-comment.txt`.** Same shape as `baseline.txt`: comment lines
   giving the commit the run was made at (the branch commit holding steps
   1–2; also note that `Sources/CumulusView/Sanitizer/` is unchanged from
   master `f3b723b`), the date, `html5lib 1.1` and the Python version, the
   input breakdown (42 + 624 + 20,000 + 20,000, seed `0x165A417153`,
   `HTMLSanitizer.comment`), then the two printed lines verbatim
   (`links-checked=…`, `parsed=… outputs-with-findings=…`). Use the numbers
   the run printed, not the ones in this plan.

7. **Oracle README.** Title and intro cover both presets (#16 and #409,
   ADRs 0031 and 0065). "Running it" keeps the one-time venv block and the
   single dump command, then one `oracle.py` command per preset, and says
   which file each reads and what each dump holds. Add a paragraph on what
   the comment preset reports (elements outside the 15, attributes outside
   `title`/`href`, `rel` or `target` off an `a`, an `a` without the exact
   pair, an `href` scheme outside the four, comments, foreign elements).
   "Baseline" names both files and gives one hand-written failing line per
   preset (for comment: `<a href="/x">x</a>` and its message). For a
   comment-preset finding say: it is a sanitizer bug, file an issue, and
   the fix adds the input to `Fixtures/corpus/comment.jsonl`. Keep the
   statement that without the env var nothing is written.

8. **Audit doc.** Delete the whole "### Not run" subsection (lines
   367–373). In "Independent checks", extend the html5lib bullet: keep the
   rich-text figure and its commit, and add the comment-preset result line,
   its `links-checked` figure, the input breakdown, the commit, and a
   pointer to `baseline-comment.txt`. Nothing else in the doc links to the
   removed heading (checked with grep).

9. **Ledger.** Tick `- [ ] #409` in `docs/issues/m4/README.md`.

10. **Gate.** Run `bin/check` (no env var set) and state the result in the
    PR body, with the step 4 messages and the step 5 result lines. The CLI
    generator is untouched, so the generator build is not needed.

## Test Strategy

- No new Swift Testing case. `SanitizerPropertyTests/oracleDump` is the
  only Swift change and stays a no-op in `bin/check`; prove that with
  `git status --porcelain` after a run without the env var.
- The dump is verified by line counts (20,624 and 40,666) and by the
  oracle reading every line as JSON.
- The Python checks are verified by the step 4 table: each new check has a
  hand-written line that must be reported, one control that must not, and
  two cross-preset lines that show the flag matters. These are run by hand
  and quoted in the PR body and README, not checked in as a test target:
  the repo has no Python test runner and the tool is review-time only.
- No golden, corpus `expected` or existing test changes. If any existing
  test needs editing, something outside this plan was touched.
- Not applicable here: MongoDB, generators, template goldens, Linux
  container probes (no path or Glibc-sensitive code is added; the Swift
  change is Foundation calls already used on the lines above it).

## Non-Goals

- No change under `Sources/`. No sanitizer fix, even a one-line one.
- No corpus entry added or changed, and no change to
  `CanonicalGrammarChecker`.
- Do not rewrite `baseline.txt` or the rich-text figure in the audit doc
  (`parsed=20622` at `bf3b94b`); the fresh rich-text count goes in the PR
  body only.
- Do not dump the depth-limited or 64-byte comment sanitizers. The
  rich-text dump covers one unlimited sanitizer and this matches it.
- Do not reproduce #408's reviewer's scratch generator (corpus-slice
  splicing) or add any new generator or fragments.
- No attribute-order or duplicate-attribute check in Python; a parsed tree
  has neither.
- No shared allowlist file, code generation, or reading of Swift sources
  from Python.
- No CI step, no `bin/check` wiring, no `requirements.txt`, no Python test
  framework, no checked-in venv or dump output.
- No second env var and no second dump test.
- Do not touch `tools/review/html5-oracle/`.
- Do not edit ADR 0031 or 0065, or `docs/plans/issue-393.md`.

## Risks

- **Network install needs consent** (step 3). Without it the issue cannot
  be finished honestly.
- **A real finding.** 40,666 outputs through a second parser may turn one
  up. The plan's answer is to stop and report, which leaves two acceptance
  criteria (baseline, audit counts) for the user to decide.
- **Unmeasured numbers.** 40,666, 20,624 and the expected messages in step
  4 were not run by the planner. If a count differs, find the cause before
  writing the baseline (a likely one would be a line-splitting difference
  between Foundation's JSON escaping and Python's file iteration; the
  existing `20622 = 622 + 20,000` baseline says there is none today).
- **Cold build.** The worktree has no `.build`, so the first
  `swift test --filter` builds the package from scratch.
- **Python version.** The system `python3` is 3.14.0; html5lib 1.1 is from
  2020. If the import fails under 3.14, report it and ask before choosing
  another interpreter or version; do not change the pin silently.

## Complexity Assessment

low — one test helper block, about forty lines of Python and three doc
edits, with no production code touched; the only gates are the install
consent and the stop-on-finding rule.
