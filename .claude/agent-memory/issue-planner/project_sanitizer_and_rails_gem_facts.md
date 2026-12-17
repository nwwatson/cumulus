---
name: cumulus-sanitizer-and-rails-gem-facts
description: Facts for any plan touching HTMLSanitizer (ADR 0031), rich-text allowlists, or claims about what Prose's Rails gems allow — Character-level scanning misses markup, entity-table compile cost, how to read the pinned gems without a bundle, Lexxy's own allowlist override, no real Prose export or Lexxy output exists
metadata:
  type: project
---

Established 2026-12-04 while planning #16 (sanitizer implementation).

- **Never scan markup with `Character`/`String` APIs.** Probed on 6.4.2:
  `"<\u{0338}script>".contains("<")` is false and `firstIndex(of: "<")` is
  nil (a combining mark fuses with the preceding scalar); same for `"`.
  `"e\u{301}" == "\u{E9}"` is true. Security-relevant string work scans
  UTF-8 bytes; tests compare `Array(x.utf8)`. `SafeHTML: Equatable` uses
  `String ==`.
- **Large lookup tables: one string literal, not a dictionary literal.**
  WHATWG's 2,231 named entities as `[String: String]` cost 1.3 s
  emit-module / 7.0 s `-O`; a multi-line string parsed lazily costs
  0.15 s / 0.26 s (6.4.2 only; 6.2 unprobed).
- CumulusView's sources contain no `import` at all (not even Foundation).
- **Reading Prose's pinned gems:** none are installed locally (no rbenv
  gems, no vendor/bundle; system ruby is 2.6). `curl
  https://rubygems.org/downloads/<gem>-<ver>.gem`, then `tar -xf` and untar
  `data.tar.gz`. Pins in `prose-rails/Gemfile.lock`: rails-html-sanitizer
  1.7.1, loofah 2.25.2, actiontext 8.1.3.1, lexxy 0.9.32 (all MIT).
  The Prose app itself cannot boot here, but single Rails files do run
  under the mise Ruby (see [[cumulus-port-admin-posts-facts]]); say which
  was read and which was run.
- **Lexxy overrides Action Text's allowlist itself:** `lib/lexxy/engine.rb`
  initializer `lexxy.sanitization` adds tags `video audio source embed
  table tbody tr th td` and attributes `controls poster data-language style
  value start` in `on_load(:action_text_content)`. Prose's
  `action_text.rb` assigns the same accessors in `after_initialize`, so the
  effective list depends on load order (unverified). ADR 0031 does not
  mention this.
- Rails' `PermitScrubber` replaces a disallowed element by its children, so
  it keeps `<script>` text; Action Text still uses the HTML4 sanitizer;
  Loofah has 27 schemes including `data`.
- **No real Prose export and no captured Lexxy output exist** in any of the
  three repos. `prose-swift/Tests/AppTests/Fixtures/prose-export/` is
  hand-written (4 bodies). A criterion that says "real export" needs an
  owner decision, not an invented fixture.
- Review-time oracle precedent: `tools/review/html5-oracle/` (html5lib in
  `.build/oracle-venv`), not a test target and not in `bin/check`.

**Why:** #16's ADR wrote the Rails lists from memory and its acceptance
assumed an export that does not exist; each fact above cost a probe.
**How to apply:** cite for #218 (post bodies), M4 comments (second
preset), M5 attachments/import cutover, and any plan that adds
byte-sensitive parsing to a runtime target. Related:
[[prose-rails-render-facts]], [[reprobe-issue-claims]],
[[spec-anchored-grammar]].

## Second policy (planned 2026-12-15, #393 / ADR 0065)

- **Recount lists an ADR counts.** ADR 0065 says "14 names" for a list of
  15 (`p strong em a code pre ul ol li blockquote br h1 h2 h3 del`); `wc -w`
  the list before a test pins the number.
- **Fixture layout pins.** `SanitizerFidelityTests.caseCount` asserts every
  directory under `Fixtures/fidelity/` is a post-preset case, and
  `CorpusEntry.expectedCounts` drives `CorpusEntry.all` (624, post-preset
  `expected`). Fixtures for another policy go in a sibling directory or a
  separately loaded file. `Sanitizer/Fixtures` is excluded whole in
  `Package.swift`.
- `HTMLAttribute.value` is already entity-decoded by the tokenizer;
  `.strip` on a void element writes nothing; a repeated attribute is always
  reported (first occurrence wins before validation).
- **swift-markdown `HTMLFormatter` shapes** (read at
  `swiftlang/swift-markdown@ea1d88b`, raw.githubusercontent, not run): raw
  HTML blocks/inline verbatim; `href="\(destination)"`, `src`, `title`
  unescaped; text escapes only `& < >`; `<br />\n`, soft break `\n`;
  `<hr />\n`; `<img src title />` with no alt; list items always wrap a
  `<p>`; `<ol start="n">`; task item `<input type="checkbox" disabled="" /> `;
  `<pre><code class="language-x">`; table with `thead`/`tbody`,
  `align`/`rowspan`/`colspan`; `<aside data-kind>` with `.parseAsides`;
  `<span data-attributes>` for inline attributes; headings carry no `id`.
- prose-rails is a git checkout now (cite its commit, not only a sha256).

## Attachments and tables (planned 2026-12-16, #443 / ADR 0075)

- **An ADR's stored-HTML sample can contradict its own rule.** 0075's
  ".post stores" sample reorders attributes although decision 2 says source
  order; its `RichText.Attachment` sketch omits `filename`/`byteSize` that
  decision 2 and ADR 0069's `Attachment(rebuiltFrom:)` need. Plan against
  the rule, list each reading in the PR body.
- **Widening the rich-text list moves pinned things outside the obvious
  goldens:** `keptElementNames` is pinned to Rails' 43 + 2 by `railsTags`
  (add a sibling list instead), `HTMLSanitizerTests` has a stripped-element
  argument list, `CanonicalGrammarChecker.isName` admits only `a-z1-6`, the
  property floors' measured figures are quoted in the audit doc, and
  `tools/review/sanitizer-oracle/oracle.py` has its own allowlist copy.
  Grep corpus inputs for the element: of 9 table-bearing lines only 4
  changed (the rest sit inside dropped `<math>`).
- A kept `iframe`'s content is dropped without a removal (`matchingIframe`
  pins `removals == []`); "emitted empty, as an iframe is" inherits that.
- `HTMLTokenizer.position` is readable, so a second reader (RichText) can
  copy untouched bytes by range; do not normalize newlines when
  pass-through must be byte-identical.
- ADR 0031 carries "extended by"/"(done: …)" pointer notes for later ADRs;
  that is the one edit an accepted ADR takes.
- prose-swift pins sanitizer removals (`PostSanitizerTests`): a framework
  allowlist change breaks it on its next cumulus bump — name it, don't fix
  it from the framework issue.
- Probed on 6.4.4 only: a method of a `Sendable` struct converts to an
  `@escaping @Sendable` closure parameter; enum cases take defaulted
  associated values.

## Sanitizer oracle (planned 2026-12-15, #409)

- `tools/review/sanitizer-oracle/` reads a JSONL dump written by
  `SanitizerPropertyTests/oracleDump` (no-op without
  `CUMULUS_SANITIZER_ORACLE_OUT`). `tools/` is not linted by `bin/check`.
- **A planner cannot run it without consent:** worktrees have no
  `.build/oracle-venv`, the main checkout has none either, and html5lib is
  not on the system python (3.14.0). The pip install needs the user's yes,
  so plan the counts as "expected, unmeasured" and make the install a
  gated step. This overrides [[spec-anchored-grammar]]'s "run the oracle
  yourself while planning" when the venv is absent.
- `baseline.txt` records the tool's first run (622 corpus entries); the
  corpus is 624 now. Baselines are point-in-time records, not refreshed.
- #408's reviewer's "60,666 outputs" came from a scratch generator that is
  not in the repo; in-repo comment input is 42 + 624 + 2 x 20,000.
