# Issue #16: Risk: no Swift HTML sanitizer for rich text

## Understanding

The design is settled: ADR 0031 (`docs/adr/0031-html-sanitizer.md`, accepted
2026-12-04, PR #231). This issue is now the implementation. The issue
*body* is superseded by the issue comment of 2026-12-04T14:45:08Z, and where
they differ the comment and the ADR win:

- The body's sketch (`try HTMLSanitizer.default.sanitize(…)`,
  `RichText(clean)`) is dead. The surface is the ADR's: `HTMLSanitizer(embeds:)`,
  a non-throwing `sanitize(_:) -> SafeHTML`, `removals(in:) -> [Removal]`,
  and `HTMLSanitizer.Embed(host:pathPrefix:)`. There is no `.default`, no
  `RichText`, no `throws`.
- `HTMLSanitizer.post` and `Embed.youTube` are **app code** (prose-swift,
  #218). They are not built here. Tests declare their own equivalents.

What gets built: a tokenizer, an allowlist, a canonical serializer and a
generated named-entity table in `CumulusView`, with no new dependency and no
`import` at all (CumulusView's sources import nothing today, not even
Foundation — verified by grep). Plus six families of tests, an allowlist
audit against four pinned gems, and the #16 ledger tick.

**Why writing our own is acceptable (the argument the implementer must
preserve).** Safety does not rest on tokenizing like a browser. It rests on
the *output grammar* (ADR decision 1 and 4): everything emitted is text with
`& < >` escaped, or an allowlisted tag with allowlisted, double-quoted,
escaped attributes. The browser parses our output, never the attacker's
input. A tokenizer bug changes how a post looks; it cannot add a tag or
attribute we did not write. Every choice below that is "safe either way" is
safe for that reason, and the test strategy checks the output grammar with a
checker that shares no code with the sanitizer.

### Facts established while planning (re-verify, do not trust blindly)

1. **No real Prose export exists.** `docs/demos/m1/README.md` says "The
   Rails Prose database has no content to export yet"; `prose-rails/storage/`
   is empty; there is no export under this repo. The only export-shaped
   data anywhere is `prose-swift/Tests/AppTests/Fixtures/prose-export/`
   (prose-swift commit `ea15a77`, 3 post bodies + 1 page body), which was
   **hand-written** for #122's importer tests. It is not a real export and
   must not be described as one. Acceptance criterion 5 ("every body in a
   real Prose export") therefore cannot be met literally today. See step 0.
2. **No captured Lexxy output exists** in any of the three repos
   (`prose-rails/test/fixtures/action_text/rich_texts.yml` and the
   prose-swift seeds hold only `<p>`, `<h2>`, one figure). Fidelity-golden
   inputs must be constructed from Lexxy 0.9.32's source and labelled as
   constructed.
3. **The four gems are not installed on this machine** (no rbenv gems, no
   `vendor/bundle`). All four pinned versions exist on rubygems.org and were
   downloaded and read while planning. SHA-256 of each `.gem`:

   | gem | sha256 |
   |---|---|
   | `rails-html-sanitizer-1.7.1.gem` | `e797a7c9b01e567307e317c576b49ab4168017e63eea4dba9ce3cb587e2f22c2` |
   | `loofah-2.25.2.gem` | `2007f746959ac65552456e04b433e83deb22759ab38c838b4445c70e43425918` |
   | `actiontext-8.1.3.1.gem` | `5da729d833d1a29cddb1eee938878e55e503d2613e00e735f5daf58c2ba98af2` |
   | `lexxy-0.9.32.gem` | `f4139804085bd87749fed1eab5f4c3b490105f480d5de8c2712ca3b8cd34c47c` |

4. **What the gem source says** (read, not run — nothing here was executed
   under Rails):
   - `rails-html-sanitizer` `lib/rails/html/sanitizer.rb`
     `DEFAULT_ALLOWED_TAGS` (line 83) is exactly the ADR's element list minus
     `figure` and `figcaption` (43 names). `DEFAULT_ALLOWED_ATTRIBUTES`
     (line 130) is `abbr alt cite class datetime height href lang name src
     title width xml:lang`. The ADR's from-memory list was right.
   - `lib/rails/html/scrubbers.rb` `PermitScrubber#scrub_node`: a disallowed
     element is replaced by its children. So Rails **keeps the text of
     `<script>` and `<style>`**; ADR 0031 drops it. That is a recorded
     difference, not a bug. With an explicit attribute list
     (`scrub_attribute?`) `data-*` is removed, as the ADR says.
   - `actiontext` `app/helpers/action_text/content_helper.rb`: the sanitizer
     is `Rails::HTML4::Sanitizer.safe_list_sanitizer` (HTML4 parser);
     defaults add `action-text-attachment`, `figure`, `figcaption` and
     `ActionText::Attachment::ATTRIBUTES` (`lib/action_text/attachment.rb`
     line 24: `sgid content-type url href filename filesize width height
     previewable presentation caption content`).
   - `loofah` `lib/loofah/html5/safelist.rb` `ACCEPTABLE_PROTOCOLS`
     (line 988) has **27** schemes including `data` (the ADR says "about
     25").
   - **Not in the ADR:** `lexxy` `lib/lexxy/engine.rb`, initializer
     `lexxy.sanitization`, sets `ActionText::ContentHelper.allowed_tags` to
     the defaults plus `video audio source embed table tbody tr th td` and
     the attributes plus `controls poster data-language style value start`,
     inside `on_load(:action_text_content)`. Prose's
     `config/initializers/action_text.rb` assigns the same two accessors in
     `after_initialize` from `sanitizer.class.allowed_tags`, so whichever
     runs last wins. Reading Rails' boot order, eager loading (production)
     fires Lexxy's hook first and Prose's assignment then replaces it, so
     production Prose would strip tables; under lazy loading (development)
     the order reverses and `iframe` would be stripped. **This was reasoned
     from source and not run.** Record it as such.
   - Lexxy's client-side DOMPurify config (`app/assets/javascript/lexxy.js`
     line 7843): `ALLOWED_HTML_ATTRIBUTES = alt class contenteditable href
     src style title`, `FORBID_ATTR = data-controller data-action`.
   - Lexxy emits things the ADR's list strips: tables (wrapped in
     `<figure class="lexxy-content__table-wrapper">`), `pre[data-language]`,
     highlight `style`, `ol[start]`, `li[value]`, and classes named
     `lexxy-content__*`. Expect these as planned losses.
5. **Swift `Character` is not safe to scan markup with.** Probed on 6.4.2:
   `"<\u{0338}script>".contains("<")` is `false`, `firstIndex(of: "<")` is
   `nil`, and `"a\"\u{0301}b".contains("\"")` is `false`, because a combining
   mark joins the preceding scalar into one grapheme. A browser sees the
   `<`. Also `"e\u{301}" == "\u{E9}"` is `true`. So the sanitizer must scan
   and compare **UTF-8 bytes** (as `HTMLBuffer` does), never `Character` or
   `String ==`, and tests must compare `Array(x.utf8)`.
6. **The entity table must not be a dictionary literal.** Probed on 6.4.2
   with the real 2,231 entries: a `[String: String]` literal costs 1.3 s to
   emit-module and 7.0 s at `-O`; one multi-line string literal parsed
   lazily into a dictionary costs 0.15 s and 0.26 s. Every app's clean build
   pays this. (Not probed on 6.2; do so in step 9.)
   `https://html.spec.whatwg.org/entities.json` fetched 2026-12-04: 145,897
   bytes, sha256
   `d741d877ac77c4194c4ad526b5b4a19aef8dfe411ab840a466891cdbb9f362e6`, 2,231
   entries, 106 without a trailing `;`, longest name 33 bytes, 93 that map
   to two code points.
7. `HTMLSanitizer` is a free name: `cannot find type 'HTMLSanitizer' in
   scope` with Foundation imported, and no hit in any package checkout
   (ADR 0023). `PublicTypeNameTests` scans `Sources/CumulusView` and will
   pick the new type up with no edit.
8. ADR 0031 decision 3's claim holds: `TocExtractor#generate_id`
   (`prose-rails/app/services/toc_extractor.rb` line 41) only ever produces
   `^[a-z0-9]+(-[a-z0-9]+)*$`.

### Interpretations this plan makes (flagged for the reviewer)

- **Truncation needs a `Removal.Kind` case the ADR sketch lacks.** Decision
  4 says truncation is "reported in `removals`", but the sketched enum has
  only `element`, `attribute`, `comment`. The plan adds `case truncated`.
  This is the smallest reading of the ADR's own text. Say so in the PR body;
  do not edit ADR 0031.
- **The 4 MiB limit also caps the output.** Escaping grows text (`<` becomes
  `&lt;`), so an input under the limit can produce output over it, and a
  second `sanitize` would then truncate: the fixed-point property would
  fail. The serializer therefore stops emitting when output plus the
  pending close tags would exceed the limit, and reports `.truncated`.
- Doctypes, processing instructions (`<?…>`), `<!…>` declarations and CDATA
  sections are all reported as `.comment`. HTML's tokenizer treats the last
  three as bogus comments outside foreign content.
- `frameborder` accepts digits only, like `width` and `height`. The ADR is
  silent; any escaped value would be safe.
- An `Embed` whose `pathPrefix` does not start with `/`, or whose `host` is
  empty or has a byte outside `[a-z0-9.-]`, matches nothing. Without this,
  `Embed(host: "www.youtube.com", pathPrefix: "")` would accept
  `https://www.youtube.comevil`. Documented in `///`; no API change.

## Milestone

**M2** (PRD §5; moved from M5 by #215). The Prose need is
`Admin::PostsController#create`/`#update` storing the editor's HTML, which
#218 ports: `Post.Draft.bodyHTML` is a `String`, and only this sanitizer may
turn it into the `SafeHTML` that public pages emit unescaped. #218 and the
M2 demo (#219) wait on it.

## ADR Coverage

**ADR 0031** covers the whole app-facing surface (`HTMLSanitizer`, `Embed`,
`sanitize`, `removals(in:)`, `Removal`), the allowlist, the URL rules, the
canonical form and the limits. It extends ADR 0002 (the `SafeHTML` fence)
and ADR 0013 (`SafeHTML` storage). No `/design-api` run is needed.

Two edges of the ADR, neither a blocker:

1. `Removal.Kind.truncated` (above). Required by decision 4, absent from
   the sketch.
2. Any **addition to the allowlist** is a change to an accepted decision.
   This plan adds none. If step 0 or the audit produces a case for one
   (tables are the likely candidate), stop and get the owner's answer; it
   lands as a new `extends 0031` record (next free number in `docs/adr/`),
   never as an edit to 0031.

## Files to Touch

Sources (new directory `Sources/CumulusView/Sanitizer/`; `CumulusCore/Routing/`
is the precedent for a subdirectory). None of them may contain an `import`.

- `Sources/CumulusView/Sanitizer/HTMLSanitizer.swift` — the public surface
  exactly as ADR 0031 sketches it, plus `Removal.Kind.truncated`; `///` docs
  with the Rails analogue (`Rails::HTML5::SafeListSanitizer`); the two
  limits as `static let` (`maximumDepth = 256`, `maximumBytes = 4 * 1024 *
  1024`), internal so tests can lower them through an internal initializer.
- `Sources/CumulusView/Sanitizer/SanitizerAllowlist.swift` — internal: the
  45 kept elements, the dropped-with-content set, the void set
  (`br hr img`), the per-element attribute table, the `allow` token list,
  the heading-id matcher. One place a reviewer reads to see the policy.
- `Sources/CumulusView/Sanitizer/HTMLTokenizer.swift` — internal byte-level
  tokenizer; its doc comment carries the spec correspondence table (below).
- `Sources/CumulusView/Sanitizer/HTMLCharacterReferences.swift` — internal
  decoding of numeric and named references, including the attribute-value
  rule.
- `Sources/CumulusView/Sanitizer/HTMLNamedEntities.swift` — **generated**,
  checked in: one string literal, parsed once. Header states source URL,
  retrieval date, sha256, and the generator command.
- `Sources/CumulusView/Sanitizer/SanitizerURL.swift` — internal: the
  three-step URL check and the exact-match embed check.
- `Sources/CumulusView/Sanitizer/SanitizerSerializer.swift` — internal: the
  open-element stack, canonical writer, depth and size limits, removal
  collection. `sanitize` and `removals(in:)` are two views of one pass.

Tests (new directory `Tests/CumulusViewTests/Sanitizer/`):

- `HTMLSanitizerTests.swift` — surface and policy unit tests.
- `HTMLTokenizerTests.swift`, `HTMLCharacterReferenceTests.swift` — the
  internals, via `@testable import CumulusView`.
- `CanonicalGrammarChecker.swift` — test support: an independent recogniser
  for the output grammar. It defines "inert". Shares no code with the
  sanitizer.
- `SanitizerCorpusTests.swift` — loads and runs the adversarial corpus.
- `SanitizerPropertyTests.swift` — seeded generator and the properties.
- `SanitizerAllowlistAuditTests.swift` — allowlist versus vendored upstream
  lists; every difference must be in a recorded table.
- `SanitizerFidelityTests.swift` — in/out goldens.
- `ProseExportRoundTripTests.swift` — env-gated; skips cleanly when unset.
- `NamedEntityTableTests.swift` — generated table equals the vendored JSON.
- `Fixtures/corpus/{owasp,portswigger,mxss,entities,hotwire,regressions}.jsonl`
  — one payload per line: `id`, `source`, `reference`, `input`, `expected`.
- `Fixtures/corpus/README.md` — provenance and licence of each source, how
  to add a payload.
- `Fixtures/fidelity/<name>/{input.html,expected.html}` and a `README.md`
  saying which inputs are constructed and from what.
- `Fixtures/upstream/{rails-html-sanitizer-1.7.1,loofah-2.25.2,actiontext-8.1.3.1,lexxy-0.9.32,prose-action-text}.txt`
  and `README.md` — the extracted lists with provenance.
- `Fixtures/whatwg/entities.json` — vendored, with its sha256 in a README.

Other:

- `Package.swift` — `CumulusViewTests` gains `exclude: ["Sanitizer/Fixtures"]`
  (the `CumulusTemplatesTests` precedent: fixtures are read through
  `#filePath`, not a resource bundle). No dependency changes.
- `tools/sanitizer/generate-entities` — the script that turns the vendored
  `entities.json` into `HTMLNamedEntities.swift`. Not run by `bin/check`.
- `tools/review/sanitizer-oracle/{oracle.py,README.md,baseline.txt}` — a
  review-time html5lib check of sanitizer output, on the model of
  `tools/review/html5-oracle/`. Not a test target, not in `bin/check`.
- `docs/security/html-sanitizer-audit.md` — the recorded comparison: every
  difference from the four gems and from Prose's initializer, the planned
  losses, the export round-trip result and its status.
- `docs/issues/m2/README.md` — tick the `#16` box; change its table row's
  needs-adr cell from `**yes**` to `no (ADR 0031)` like its neighbours.
- `docs/PLAN.md` — the standing-risk bullet says "No Swift HTML sanitizer
  exists"; reword to say it exists (ADR 0031) and that its corpus is the
  standing regression suite.
- `.claude/agent-memory/` — commit any memory files the agents wrote (they
  are versioned on purpose); stage explicit paths.

**Must not be touched:** `Sources/CumulusView/RenderContext.swift`, anything
under `Sources/CumulusCore/`, and `Sources/CumulusView/SafeHTML.swift` (the
sanitizer calls `SafeHTML(trusted:)`; the type does not change). #209 is
editing `RenderContext` and CumulusCore in parallel. Accepted ADRs are not
edited.

## Order of Operations

**0. Blocking gate: the export criterion.** Before writing code, put this
question to the owner on #16 and record the answer in the PR body:

> Criterion 5 needs a real Prose export and none exists (fact 1). Either
> (a) supply one — a `prose:export` directory from production Prose, used
> through `CUMULUS_PROSE_EXPORT_DIR` and never committed — or (b) accept
> that this PR ships the round-trip *test* and runs it only against the
> hand-written prose-swift fixture, with the real run left open as a named
> follow-up before the M5 cutover.

Under (b): file the follow-up issue, add its box to
`docs/issues/m2/README.md`, and state in the audit doc and PR body that
criterion 5 is **not met**, only prepared. Do not copy the prose-swift
fixture into this repo under a name that suggests real content, and do not
write a new "export" by hand. Everything else in this plan proceeds either
way.

**Decided 2026-12-04 by the owner: (b).** Ship the test plus the fixture run.
Mark criterion 5 not met. File a follow-up issue for the real-export run.
The orchestrating session files the issue and ticks the box at commit time.
The implementer should not file it.

Also rebase on `origin/master` first (`0b8c0a8` at planning time).

**1. Vendor the inputs** (the only step that touches the network; nothing
fetches at test time).
- Download the four `.gem` files from `https://rubygems.org/downloads/`,
  check each sha256 against fact 3, extract each into its own scratch
  directory outside the repo.
- Write each `Fixtures/upstream/*.txt` as plain sections of one name per
  line (`[tags]`, `[attributes]`, `[protocols]`, …) copied from: 
  `rails-html-sanitizer` `lib/rails/html/sanitizer.rb` (`DEFAULT_ALLOWED_TAGS`,
  `DEFAULT_ALLOWED_ATTRIBUTES`); `loofah` `lib/loofah/html5/safelist.rb`
  (`ACCEPTABLE_PROTOCOLS`, `ATTR_VAL_IS_URI`); `actiontext`
  `app/helpers/action_text/content_helper.rb` (`sanitizer_allowed_tags`,
  `sanitizer_allowed_attributes`) and `lib/action_text/attachment.rb`
  (`ATTRIBUTES`, `tag_name`); `lexxy` `lib/lexxy/engine.rb`
  (`lexxy.sanitization`) and `app/assets/javascript/lexxy.js`
  (`ALLOWED_HTML_ATTRIBUTES`, `DEFAULT_TAG_ATTRIBUTES`, `FORBID_ATTR`);
  and `prose-rails/config/initializers/action_text.rb` (prose-rails is not a
  git repository, so record the file's sha256 instead of a commit).
- `Fixtures/upstream/README.md`: per file, the gem, version, `.gem` sha256,
  source path and line range, licence (all four gems are MIT), date.
- Save `entities.json` to `Fixtures/whatwg/`, check the sha256 in fact 6.
- Verify: the `[tags]` section of the Rails file has 43 names.

**2. Entity table.** Write `tools/sanitizer/generate-entities`; generate
`HTMLNamedEntities.swift` as one multi-line string literal (name, space,
value as `\u{…}` escapes so the file stays ASCII) with a lazily built lookup.
Keep names without `;` distinct from names with it. Write
`NamedEntityTableTests`: every JSON entry is in the table with the same
scalars, and the count is 2,231. Verify: the test passes; `swift build`
time for CumulusView does not visibly change.

**3. Character references** (`HTMLCharacterReferences.swift`), following
WHATWG HTML §13.2.5.72–80:
- numeric: decimal and hex, optional `;`; `0`, surrogates and values above
  `0x10FFFF` give U+FFFD; `0x80`–`0x9F` use the spec's Windows-1252 table;
- named: longest match against the table, so `&notit;` is `¬it;`;
- in an attribute value, a match with no `;` followed by `=` or an ASCII
  alphanumeric is **not** decoded (so `?a=1&copy=2` survives);
- anything else leaves the `&` as text.
Safety does not depend on this matching the browser, because the decoded
value is what gets re-escaped and emitted; link fidelity does. Verify with
`HTMLCharacterReferenceTests`.

**4. Tokenizer** (`HTMLTokenizer.swift`), over `[UInt8]`/`String.utf8`.
Tokens: text, start tag (name, attributes in source order, self-closing
flag), end tag, comment-like. Preprocess CRLF and lone CR to LF. The doc
comment must hold this table (WHATWG §13.2.5 state → what we do):

| Spec state | Modelled as |
|---|---|
| Data (.1) | `<` opens a tag, `&` a reference, else text |
| Tag open (.6) | ASCII letter → start tag; `/` → end tag open; `!` → markup declaration; `?` → bogus comment; else `<` is text |
| End tag open (.7) | letter → end tag; `>` → nothing; else bogus comment |
| Tag name (.8) | ends at tab/LF/FF/space, `/`, `>`; ASCII-lowercased; EOF drops the tag |
| Before/in/after attribute name (.32–.34) | name ends at whitespace, `/`, `>`, `=`; a leading `=` and any `"`, `'`, `<` are part of the name, as in the spec |
| Before value, double/single/unquoted (.35–.38) | unquoted ends at whitespace or `>` only; backtick is an ordinary byte |
| After quoted value (.39), self-closing (.40) | missing whitespace tolerated; `/` not followed by `>` ignored |
| Bogus comment (.41) | to the first `>` or EOF |
| Markup declaration open (.42) | `--` → comment; anything else (`DOCTYPE`, `[CDATA[`, other) → to the first `>` |
| Comment states (.43–.52) | ends at `-->` or `--!>`; `<!-->` and `<!--->` are empty comments; EOF ends it |
| RCDATA/RAWTEXT/script/PLAINTEXT, CDATA section, DOCTYPE states | not modelled as states: see "collapses" |

Collapses, each stated in the doc comment with its reason: (a) CDATA is a
bogus comment even inside dropped `svg`/`math`, where a browser would read
to `]]>`; (b) all DOCTYPE states end at the first `>`, which the spec's
states also do; (c) raw-text content is handled by the serializer's drop
mode (step 6), not by tokenizer states. All three are safe because nothing
from those regions is emitted except through the canonical writer.
Verify with `HTMLTokenizerTests`, one case per table row, including EOF in
every state.

**5. URL and embed checks** (`SanitizerURL.swift`), on the decoded value:
- strip leading and trailing bytes `0x00`–`0x20`; delete every tab, LF, CR;
- if a `:` occurs before any `/`, `?`, `#`, the bytes before it are the
  scheme, ASCII-lowercased and compared with the allowlist (`http https
  mailto tel` for `href`/`cite`; `http https` for `img src`); anything else
  fails, so a path like `foo:bar` fails closed;
- no `:` before those bytes means no scheme: allowed;
- the value **emitted** is the cleaned value, so the browser's URL parser
  sees exactly what was checked;
- embed: the raw decoded value must equal `https://` + host + pathPrefix +
  1–64 bytes of `[A-Za-z0-9_-]`, with nothing stripped and nothing after.

**6. Allowlist and serializer.** Rules, all from ADR 0031 decisions 2–4:
- Kept element: emit `<name` + kept attributes + `>`; push unless void.
- Attributes: first occurrence of a name wins **before** validation (a
  failing first `href` is dropped and a later `href` is not used); per-
  element table; `class title lang` on every kept element; `width`,
  `height`, `frameborder` digits only; `loading` is `lazy` or `eager`;
  `id` only on `h2 h3 h4` and only matching the heading-id pattern;
  `allowfullscreen` emitted as `allowfullscreen=""`; `allow` rewritten to
  the kept tokens joined by `; `. Every `data-*`, `style`, `on*`, `name`,
  `target`, `rel`, `srcset` falls out because nothing lists it — and gets an
  explicit test anyway.
- Unknown element: tag dropped, content kept.
- Dropped-with-content: `script style textarea title xmp noembed noframes
  noscript` and a non-matching `iframe` skip to a case-insensitive
  `</name` followed by whitespace, `/` or `>`; `plaintext` skips to the end;
  `template object svg math select` skip tokens with a same-name depth
  count to the matching end tag; `embed` is void, so only the tag goes. No
  end found means everything to the end of input is dropped.
- Matching `iframe`: emit `<iframe …></iframe>` at once, then skip its
  content as above. This is the only way `iframe` is ever written.
- End tag: if the name is on the stack, close down to it; otherwise drop.
- At a depth of 256 a start tag is dropped (content kept) and reported.
- Text: decoded, U+0000 removed, then `&`→`&amp;`, `<`→`&lt;`, `>`→`&gt;`,
  U+00A0→`&nbsp;`. Attribute values: `& < > "` escaped, U+0000 removed.
- At the end, close everything still open.
- Size: read at most `maximumBytes` of input, cutting at a token start; stop
  emitting when output + the next token + all pending close tags would pass
  `maximumBytes`; either case reports one `.truncated`.
- Removals, in document order, one per occurrence: `.element(name)` for a
  stripped, dropped or depth-flattened element; `.attribute(element:name:)`
  for any attribute present in the input and absent or narrowed in the
  output; `.comment`; `.truncated`. **Not** removals: re-serialization
  (`<br/>`, quoting, case, entity spelling), stray end tags, auto-closing,
  CR/LF folding. The invariant to hold: `removals(in: sanitize(x).value)`
  is empty.

**7. Public surface** (`HTMLSanitizer.swift`) and `HTMLSanitizerTests`.
Verify with `swift build` and that suite.

**8. The checker, corpus, properties, audit, goldens, round-trip** — the
bulk of the work; see Test Strategy. Build the checker first and the corpus
second, so every later test has "inert" defined.

**9. Linux.** CI is off. In a `swift:6.2-noble` container on its native
filesystem (pipe `git archive "$(git write-tree)"` in; do not bind-mount
the worktree), run `swift build` and `swift test --filter CumulusViewTests`.
Confirm the entity file compiles in comparable time on 6.2.

**10. Review-time oracle.** Write `tools/review/sanitizer-oracle/`. With
`CUMULUS_SANITIZER_ORACLE_OUT` set, one test writes `{input, output}` JSON
lines for the whole corpus and the generated inputs. `oracle.py` (html5lib
1.1 in `.build/oracle-venv`, as the existing tool's README describes)
parses each output as a fragment inside `<div>` and reports any element,
attribute or URL scheme outside the allowlist. Run it, commit the counts as
`baseline.txt`, quote the last line in the PR body. Expected:
zero findings. This is the independent check of the ADR's claim that every
HTML5 parser reads the canonical grammar the same way.

**11. Docs.** Write `docs/security/html-sanitizer-audit.md`: the difference
table (facts 4 above are the starting list — re-derive each from the
extracted source and cite path and line), the Lexxy inventory, planned
losses, the round-trip result and whether criterion 5 is met. Update
`docs/PLAN.md`. Tick the ledger.

**12. Gate and PR.** `swift format --in-place --recursive Sources Tests
Plugins`, then `bin/check`. Open a PR against `master` (never `main`). The
PR body states: the `bin/check` result; the container result; the oracle
line; the step-0 answer; `Removal.Kind.truncated` and the output cap as
readings of ADR 0031; that no dependency was added (`git diff master --
Package.resolved` is empty); that `RenderContext` and CumulusCore are
untouched (`git diff --stat master`). Commit message bodies name M2.
Order the commits as the steps are ordered so a reviewer can read them one
at a time.

## Test Strategy

All Swift Testing, in `Tests/CumulusViewTests/Sanitizer/`. Fixtures are
read through `#filePath`. No test touches the network. Every byte
comparison uses `Array(x.utf8)`, never `String ==` (fact 5). Every suite
that loads fixtures pins the expected count, so a path that resolves
nothing fails instead of running zero cases (the `expectedMirroredCount`
precedent in `CompiledGoldenTests.swift`).

**`CanonicalGrammarChecker` — the definition of inert.** A small recogniser
written from ADR decision 1's grammar, not from the sanitizer:
- outside tags there is no `<` or `>`, and every `&` begins one of
  `&amp; &lt; &gt; &quot; &nbsp;`;
- every tag is `<name( attr="value")*>` or `</name>`, names lowercase, in
  its own hard-coded copy of the allowlist; values contain no `"`, `<`, `>`;
- attribute names are allowed for that element; none starts with `on` or
  `data-`; none is `style`, `name`, `srcset`, `target`;
- `href`, `src`, `cite` values pass its own scheme check after its own
  five-entity decode;
- tags balance; `iframe` is followed immediately by `</iframe>`; depth is at
  most 256.
The checker has its own tests: it must *reject* a hand-written list of bad
outputs (`<script>`, `<p onclick="x">`, `<a href="javascript:x">`,
`<a href="jav&#x09;ascript:x">`, an unbalanced tag, a raw `<` in text, a
`"` in a value). Without those, a checker that accepts everything would
pass the corpus.

**`@Suite("HTMLSanitizer adversarial corpus")`** — parameterised over every
JSONL entry. For each: (1) the checker accepts `sanitize(input)`, with
embeds both empty and `[youTube]`; (2) with `[youTube]`, the output equals
`expected` byte for byte; (3) `sanitize` of the output is the output; (4) `removals(in: output)`
is empty. A separate case fails if any entry has an empty `source` or
`reference`, or a duplicate `id`.
- `expected` is written by hand or by a throwaway script whose output the
  implementer then reads line by line. There is **no update mode** for this
  file: blessing a hole must not be one command.
- `reference` must be the URL (and section, vector name or CVE id) the
  payload was actually taken from. Do not cite from memory; a citation the
  implementer did not open is a defect.
- Required coverage, by file:
  - `owasp.jsonl` — the OWASP XSS Filter Evasion Cheat Sheet, every vector
    that is HTML (not JS-context-only).
  - `portswigger.jsonl` — PortSwigger's XSS cheat sheet: every event-handler
    attribute name it lists (one payload per name is enough), plus its
    protocol, encoding and restricted-character sections.
  - `mxss.jsonl` — ADR 0031's list: `noscript`, `svg`/`math` namespace
    confusion, `</p>` inside foreign content, backtick and unquoted
    attributes, `<!-->`, nested comments; plus published sanitizer bypasses
    for DOMPurify, jsoup (the control-character `javascript:` case the ADR
    cites), Loofah and rails-html-sanitizer, each with its advisory.
  - `entities.jsonl` — schemes hidden by named, decimal, hex, zero-padded
    and semicolon-less references (`&colon;`, `&#58`, `&#x3a`, `&Tab;`,
    `&NewLine;`), leading control bytes, embedded tab/CR/LF, mixed case,
    `data:` in `img src`, `//host`, U+00A0 before a scheme.
  - `hotwire.jsonl` — `data-turbo-method`, `data-turbo-confirm`,
    `data-turbo-stream`, `data-turbo-frame`, `data-turbo-action`,
    `data-controller`, `data-action`, `data-*-target`, and `<turbo-frame
    src>` / `<turbo-stream>` elements; reference the Turbo and Stimulus
    handbooks.
  - `regressions.jsonl` — cases this plan found: `<\u{0338}script>`,
    a combining mark after a quote, duplicate `href` with a bad first one,
    `<iframe src>` variants around the embed rule (port, userinfo, query,
    fragment, trailing slash, uppercase host, 65-byte id), heading ids that
    fail the pattern, an `Embed` with an empty path prefix, NUL bytes,
    2 MiB of `<`.
  Future reports are appended here; the README says so.

**`@Suite("HTMLSanitizer properties")`** — a hand-written SplitMix64
generator with a fixed seed (no dependency; `tools/review/html5-oracle/Probes.swift`
is the precedent). Inputs are sequences drawn from an alphabet of hostile
fragments: `<`, `>`, `"`, `'`, `` ` ``, `=`, `/`, `&`, `;`, `#`, `!`, `-`,
`]`, `?`, whitespace, NUL, tab, CR, LF, a combining mark, kept and dropped
element names in mixed case, allowed and forbidden attribute names, scheme
and entity fragments, `<!--`, `-->`, `<![CDATA[`, `]]>`. Run a fixed count
(start at 20,000; lower it only if the suite takes over about ten seconds
in debug) and, on failure, print the seed, the index and the input.
Asserted for every generated input and every corpus input:
- `sanitize(sanitize(x).value)` equals `sanitize(x)`;
- the checker accepts the output;
- the sanitizer's own tokenizer, run over the output, yields only
  allowlisted element and attribute names (the ADR's wording);
- `removals(in: sanitize(x).value)` is empty;
- output size is at most `maximumBytes`.

**`@Suite("HTMLSanitizer")`** — named cases for each row of the ADR's
tables: every kept element round-trips; every dropped-with-content element
loses its content; unknown elements keep theirs; each per-element attribute
is kept on its element and dropped elsewhere; each URL rule; each embed
rule and the `allow` filter; heading ids; each canonical-form bullet of
decision 4 (`<br/>`, case, quoting, entity normalisation, unclosed, stray
end tag). One test asserts the kept-element list shares nothing with the
tokenizer-state-switching elements (`script style title textarea xmp
iframe noembed noframes noscript plaintext`).

**Limits** (same suite): 257 nested `<div>` gives depth 256 and one
`.element("div")`; 300 gives 44. Using the internal initializer with a
small `maximumBytes`: input over the limit is cut at a token boundary,
closed properly, and reports `.truncated`; text that grows past the limit
through escaping is cut and still a fixed point. One case runs the real
4 MiB limit on a repeated realistic body under `.timeLimit(.minutes(1))`,
and one runs 100,000 attributes on a single tag, to catch quadratic paths.

**`@Suite("HTMLSanitizer allowlist audit")`** — reads `Fixtures/upstream/`.
Builds Prose's effective lists (Rails defaults + the Prose initializer's
additions) and asserts that the difference from ours, in each direction,
equals a table in the test of `name: reason`. Adding or removing an
allowlist entry without recording it fails. Also asserts our schemes are a
subset of Loofah's and that Lexxy's extra tags and attributes are each
either kept or listed as a planned loss.

**`@Suite("HTMLSanitizer fidelity")`** — one directory per case:
headings, lists (ordered, nested), code blocks, figures with captions,
links, inline formatting, a table (pinning the planned loss), and the
YouTube partial copied from
`prose-rails/app/views/youtube_videos/_youtube_video.html.erb` with a
sample id. The YouTube case runs with `embeds: [youTube]` and again with
none. Asserts output equals `expected.html` and that
`sanitize(expected) == expected`. Lexxy inputs are constructed from the
node export code in `lexxy.js` 0.9.32; the fixtures README says so and names
the functions read. If the owner can paste real editor output, replace the
constructed inputs and say so. These are new goldens; no existing golden
changes, and `bin/check`'s golden step is unaffected.

**`@Suite("Prose export round-trip")`** — reads
`CUMULUS_PROSE_EXPORT_DIR`; for each line of `posts.jsonl` and `pages.jsonl`
asserts `removals(in: content_html)` is empty with `embeds: [youTube]`,
naming the record's `slug` on failure. When the variable is unset the test
skips cleanly, in the spelling the Mongo-gated suites use. The implementer
runs it once against `../prose-swift/Tests/AppTests/Fixtures/prose-export`
and records the result in the audit doc as a fixture run. (Read by eye
while planning, those four bodies use only `div`, `h2`, `h3`, `p`,
`strong`, `figure`, `figcaption`, `span`, `img` with `class`, `id`,
`loading`, `src` — all kept.)

**Existing tests:** none should change. `PublicTypeNameTests` picks up
`HTMLSanitizer` by scanning. If it fails, the name clashes and that is a
finding, not something to suppress.

## Non-Goals

- `HTMLSanitizer.post`, `Embed.youTube`, `Post.apply`, TOC anchors,
  `bodyPlain`, reading time: app code, #218.
- Any change to `SafeHTML`, `HTMLBuffer`, `RenderContext`, or CumulusCore.
- A configurable `allowedTags`/`allowedAttributes` API, a second preset for
  comments (M4), `<action-text-attachment>` (M5). ADR 0031 rejects or
  defers each.
- Adding tables, `style`, `data-language`, `<s>`/`<u>` or anything else to
  the allowlist. Record the loss; a change needs the owner and an
  `extends 0031` record.
- The re-clean task of decision 5, and any "run a one-off task" mechanism.
- A tree builder, an HTML parser API, or exposing the tokenizer publicly.
  Do not make `HTMLTokenizer` or the entity table `public` or `package`.
- A CSP, a sanitize-on-render backstop, a CSS sanitizer.
- A property-testing or HTML-parsing dependency, in any target. html5lib
  stays a review-time Python tool outside the package.
- An update/bless mode for the corpus.
- Editing ADR 0031, or refactoring the M1 importer to sanitize.
- Committing real Prose content, or fabricating an export.
- Reusing `CumulusTemplates`' `MarkupContext` scanner. It is a different
  target (the view runtime must not link the compiler) with a different
  job.

## Risks

- **Criterion 5 cannot be met as written** (step 0). The PR must not tick
  it silently.
- **Grapheme handling** (fact 5) is the easiest way to write a hole here.
  Any `Character`, `String.contains`, `split`, `hasPrefix` or `==` on
  markup in the sanitizer sources is a review finding.
- **The Lexxy/Prose allowlist order** (fact 4) is unverified. If production
  Prose really serves tables, the first real export will show `table`
  removals and the owner must choose between a loss and an ADR record.
  Nothing in this repo can settle it; running prose-rails can.
- **Corpus licensing.** The repo has no LICENSE file. OWASP's cheat sheets
  are CC BY-SA; check PortSwigger's terms before copying payloads verbatim.
  Where a licence does not allow copying, write an equivalent payload and
  cite the technique. Record each source's licence in the corpus README.
- **Size of the PR.** A security-critical component with around 20 new
  files. Keep it one PR (a public sanitizer without its corpus should not
  land), with commits in step order.
- **Compile time** of the entity table on 6.2 is unprobed; the string-blob
  form was measured only on 6.4.2.
- **swift-format** lints `Tests/` recursively at 110 columns. Long payloads
  live in JSONL for that reason; do not inline them in Swift.
- **Parallel work.** #209 edits `RenderContext` and CumulusCore. The only
  shared file here is `Package.swift` (one `exclude:` on one test target);
  rebase before pushing.
- **Linux.** Fixture loading through `#filePath` and `JSONDecoder` must be
  proven in the container; nobody else will catch a case-sensitive path.
- **`SafeHTML: Equatable` uses `String ==`**, which treats canonically
  equivalent strings as equal. The sanitizer is unaffected, but tests that
  compare `SafeHTML` values directly would hide a byte difference.

## Complexity Assessment

**high** — the label fits. The code is a hand-written, spec-anchored
tokenizer, a 2,231-entry entity table and a serializer with two limits,
and it is the entire XSS boundary with no CSP behind it; the tests are six
families including a cited adversarial corpus, an independent grammar
checker and an audit against four gems' source, and one acceptance
criterion depends on data that does not exist yet.

## Amendment 1: review follow-up (2026-12-04, owner approved "Fix all five")

The issue-reviewer's comment on #237 found no blocking issues. These are its five should-fix items, as build steps R1–R5. The owner approved all five. They do not change the API or the allowlist.

**R1. Report input swallowed by an unterminated tag.** When the input ends inside a tag (`HTMLTokenizer.swift` ~357-360), the dropped bytes are currently silent. Two examples:
- `keep <p title="oops>rest <b>bold</b> end` gives `keep ` with removals `[]`.
- `<img src=x onerror=alert(1)//` gives the empty string with removals `[]`.

What to do:
- Keep dropping the bytes; that output is correct and safe.
- Report the drop in `removals(in:)` so `[]` keeps meaning "nothing lost". Prefer reusing an existing `Removal.Kind` that fits, such as `.element(name)` for a named tag or `.truncated`. Add a case only if neither fits honestly, and say so in the PR body.
- Update the doc comment at `HTMLSanitizer.swift` ~117-120 and the audit doc.
- Add corpus or unit regressions for both examples, with pinned outputs and removals.

**R2. Make `CanonicalGrammarChecker` as strict as "inert" means.** In `Tests/.../CanonicalGrammarChecker.swift`:
- Take the sanitizer's embeds as input, and accept `iframe` only when its `src` matches one of them, with the same host and path-prefix rule. The current check accepts any `https://`.
- Reject `iframe` entirely when there are no embeds.
- Validate attribute values the way `tools/review/sanitizer-oracle/oracle.py` does: the `id` charset, digits-only `width`/`height`/`frameborder`, the `loading` enum and the `allow` tokens.
- Reject NUL and C0 controls other than tab, LF and CR in output.
- Add each new rule to the checker's must-reject self-suite.
- Keep the checker independent: no code shared with the sanitizer.

**R3. Widen the property generator.** In `SanitizerPropertyTests.swift`:
- Add whole-tag fragments: `<div>`, `</div>`, `<p>`, `<h2 id="…">` with both valid and invalid ids, and `<blockquote>`.
- Add colon-less scheme spellings: `javascript&colon;`, `java&#x09;script&colon;`.
- Add a sanitizer run with `maximumDepth` of 1 and 2.
- Assert coverage, not just that the run passes: over the run, the depth limit is reached at least N times and heading ids survive at least M times. Choose N and M from measured values and record them.
- Keep the seeds fixed and the runtime reasonable.

**R4. Correct the audit doc's `svg`/`math` row.** At `docs/security/html-sanitizer-audit.md:69`, Action Text sanitizes through `Rails::HTML4`, which uses libxml2's HTML4 parser. That parser probably does not namespace svg/math, so Rails' namespaced-node prune would not fire and their children would be kept.
- Read the vendored or downloaded loofah/nokogiri source to settle this, without running Rails.
- Record what the source shows; if it is not conclusive, record it as unverified.
- State that ours is the stricter side.
- Fix the PR body's "Rails parity" bullet to match. The orchestrator edits the PR body, so report the corrected wording.

**R5. Document the remaining public API.** Add `///` comments, with the Rails analogue where one exists, to `Embed.init(host:pathPrefix:)`, `Removal.Kind` and `Removal.kind`. Sweep the sanitizer for any other undocumented `public` declaration.

**Nits, in scope because they are cheap:**
- Comment the flattening behaviour at `SanitizerSerializer.swift` ~104-107: a flattened element's end tag closes the nearest same-name ancestor.
- Say clearly in the `Embed` doc comment that an invalid `Embed` matches nothing.

Never weaken an existing corpus expectation. If R2's stricter checker fails a sanitizer output, that is a finding to report, not a reason to loosen the rule.
