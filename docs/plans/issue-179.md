# Issue #179: Gap: XMLBuffer passes XML-forbidden control characters through (ill-formed feed from one bad title)

## Understanding

`XMLBuffer.text` (all three overloads funnel into
`HTMLBuffer.appendEscaped(_:into:)`) escapes `& < > " '` and nothing else.
A C0 control character XML 1.0 forbids (U+0000–U+0008, U+000B, U+000C,
U+000E–U+001F), or U+FFFE / U+FFFF, in any interpolated value is copied into
the document, and the whole document then fails to parse. The issue asks
for those code points to be substituted the way Rails' Builder substitutes
them, inside the one shared escaper, without changing a byte of
`HTMLBuffer`'s output.

### RESOLVED (2026-11-12): substitute is U+FFFD, matching Builder

At the plan gate the user chose **U+FFFD, match Builder**. The issue body has
been amended accordingly (criteria 1, 2, 4, the API example and the Rails
analogue paragraph now say U+FFFD). Step 0's gate is satisfied; build
against U+FFFD. The original blocking note is kept below for the record.

### (Was BLOCKING) the issue's `*` is not what Builder does

The issue says Builder replaces forbidden characters with `*`, and
acceptance criterion 1 says "with `*`". Criterion 4 says the output must be
"compared with real Builder output". **These two criteria contradict each
other**, measured on the gems Prose actually runs (Ruby 3.4.4, builder
3.3.0, the versions in `prose-rails/Gemfile.lock` and `.ruby-version`):

- `Builder::XChar::REPLACEMENT_CHAR` is `"�"` whenever
  `String.method_defined?(:encode)` — every Ruby since 1.9. `'*'` is the
  fallback for Ruby 1.8 without `$KCODE == 'UTF8'`
  (`builder-3.3.0/lib/builder/xchar.rb` lines 84–91). No supported Rails
  runs there.
- Replayed: `Builder::XmlMarkup.new.title("ctl\u000Bx\u0000y\u001Fz")`
  returns `<title>ctl\u{FFFD}x\u{FFFD}y\u{FFFD}z</title>`.

**This plan is written against "match Builder": the substitute is U+FFFD
REPLACEMENT CHARACTER (UTF-8 `EF BF BD`), not `*`.** That follows the
issue's own stated intent ("Same substitution here", "plan should check
Builder's table and match it") and the planner rule that a `kind:gap` is
planned against the Rails app's actual behaviour rather than the issue's
summary of it. It does **not** satisfy criterion 1 as literally written.
Nobody has approved that reading yet: the approval gate after this plan must
either amend the issue (criterion 1, the API example `"ctl*x"`, and the
"Rails analogue" paragraph) to U+FFFD, or say explicitly that `*` is wanted
anyway. If `*` is chosen, the code and tests below change by one constant
and the expected strings, but criterion 4 ("compared with real Builder
output") cannot then be met and must be dropped from the issue, and ADR 0022
below must record a divergence from Builder instead of parity. The
implementer must not pick between them.

Either substitute makes the document well-formed; the choice is about parity
and about what a reader sees (`\u{FFFD}` renders as the standard
"replacement" glyph; `*` is indistinguishable from an author's asterisk).

### Builder's full table (measured, every scalar U+0000–U+10FFFF)

Replay command — run it from the Rails app so Bundler picks the locked gem;
ASCII-only, so no shell-encoding hazards. The build stage re-runs exactly
this and pastes the output into the PR body:

```sh
cd ~/Projects/full-stack-vapor/prose-rails && bundle exec ruby -e 'require "builder"; puts "ruby #{RUBY_VERSION} builder #{Gem.loaded_specs["builder"].version} replacement U+%04X" % Builder::XChar::REPLACEMENT_CHAR.ord; d = Hash.new { |h, k| h[k] = [] }; ((0..0xD7FF).to_a + (0xE000..0x10FFFF).to_a).each { |cp| next if [38, 60, 62].include?(cp); o = Builder::XmlMarkup.new.t([cp].pack("U"))[3..-5]; d[o.unpack("U*").map { |c| "U+%04X" % c }.join(" ")] << cp unless o == [cp].pack("U") }; d.each { |o, cps| puts "#{o} <- " + cps.map { |c| "%04X" % c }.join(" ") }; pin = Builder::XmlMarkup.new.title("ctl\u000Bx\u0000y\u001Fz"); puts pin.unpack("U*").map { |c| c < 0x80 ? c.chr : "\\u{%04X}" % c }.join'
```

Output observed while planning (2026-11-12; takes about a minute):

```
ruby 3.4.4 builder 3.3.0 replacement U+FFFD
U+FFFD <- 0000 0001 0002 0003 0004 0005 0006 0007 0008 000B 000C 000E 000F 0010 0011 0012 0013 0014 0015 0016 0017 0018 0019 001A 001B 001C 001D 001E 001F FFFE FFFF
U+20AC <- 0080
U+201A <- 0082
… (27 lines in all: U+0080–U+009F except 0081, 008D, 008F, 0090, 009D, each mapped to its Windows-1252 character)
U+0178 <- 009F
<title>ctl\u{FFFD}x\u{FFFD}y\u{FFFD}z</title>
```

What that settles:

1. **U+FFFE and U+FFFF → U+FFFD**, the same substitute as the C0 controls.
   Builder does not drop them. They are outside XML 1.0's `Char` production
   and both parsers reject them raw (see Risks), so the framework matches
   Builder: replace with U+FFFD.
2. **Nothing else is replaced.** U+0009, U+000A, U+000D, U+007F, U+FFFD
   itself, the other noncharacters (U+FDD0–U+FDEF, U+1FFFE, U+10FFFF …) all
   pass through Builder unchanged, and all are legal XML 1.0 `Char`s.
3. **Builder does one more thing the framework will not copy:** it
   transliterates 27 C1 controls (U+0080–U+009F) to Windows-1252 characters
   (`XChar::CP1252`, a 2004-era repair for mislabelled Windows text). Those
   code points are legal XML 1.0; this is not a well-formedness matter, the
   issue does not ask for it and no Prose need pulls it. Deliberate
   divergence, recorded in ADR 0022 (Non-Goals).
4. **Existing, unchanged divergence:** Builder escapes only `& < >` in
   element text (and `"` → `&quot;`, LF → `&#10;`, CR → `&#13;` in attribute
   values); Cumulus escapes `& < > " '` everywhere. Parse-equivalent in
   element text. So a byte-for-byte comparison with Builder is only valid
   for inputs without quotes — the pins below use such inputs.
5. Lone surrogates and invalid UTF-8 (which Builder re-reads as ISO-8859-1)
   cannot occur in a Swift `String`; nothing to decide.

### How the escaper is shared today

`Sources/CumulusView/HTMLBuffer.swift`:

- `private static func appendEscaped(_ bytes: UnsafeBufferPointer<UInt8>, into storage: inout [UInt8])`
  (line 195) — the byte scanner: one `switch` on each byte, flushes clean
  runs, appends an entity. The only escaper in CumulusView.
- `static func appendEscaped(_ string: String, into storage: inout [UInt8])`
  (line 180, internal) — finds contiguous UTF-8 or copies once (the bridged
  `NSString` fallback), then calls the scanner. Callers: `HTMLBuffer`'s
  private instance `appendEscaped`, `HTMLBuffer.escape(_:)`, and the three
  `XMLBuffer.text` overloads (`XMLBuffer.swift` lines 87, 96, 104).
  `TextBuffer` does not call it.

The fix keeps that shape: the **one** scanner gains a mode, so XML gets the
substitution in the same pass and HTML's `switch` arms are untouched. No
pre-pass, no second scanning loop, no copy of the five cases.

## Milestone

M1 (Prose public site, read-only). Prose need: `/feed` and `/sitemap`
(`prose-rails/app/views/feeds/index.xml.builder`,
`sitemaps/index.xml.builder`, ported in #126) must stay parseable whatever is
in a post title, description, body, author name, category or tag — every one
of those reaches the document through `xml.<tag> value`, which Builder
sanitises. #127's demo runs `xmllint` over the real export. Listed in
`docs/issues/m1/README.md` under "Follow-ups filed during M1".

## ADR Coverage

**No new app-developer-facing API surface** — no new type, method or
overload; `/design-api` is not needed.

There is an ADR gap of a different kind, and this plan closes it in the same
PR: ADR 0012's "Decided edges" says `XMLBuffer.text` "uses `HTMLBuffer`'s
five-character escaper … so everything that escaper produces is well-formed
XML". That sentence is false today and, after this change, incomplete.
Accepted ADRs are never edited (`docs/adr/README.md`), so the PR adds
**`docs/adr/0022-xml-buffer-replaces-forbidden-characters.md`**, status
`accepted · <date> · extends 0012 "Decided edges" (does not supersede it)`,
in the shape of ADR 0021. 0022 is the next free number on `origin/master`
(checked 2026-11-12; re-check with `ls docs/adr` in step 0). The issue asks
for the U+FFFE/U+FFFF decision "recorded in the PR"; the ADR is that record
made durable, and the PR body links it. If the approval gate would rather
have the decision go through `/design-api` first, that is the gate's call —
flagged here, not assumed.

## Files to Touch

- `Sources/CumulusView/HTMLBuffer.swift` — the private byte scanner and the
  internal `String` overload of `appendEscaped` gain one mode parameter
  (replace XML-forbidden code points: yes/no). HTML call sites pass "no";
  the five entity cases and `escape(_:)`'s public signature are unchanged.
  Update the "The one escaper in CumulusView" doc comment to say the XML
  caller asks for the substitution and why it lives in the shared pass.
- `Sources/CumulusView/XMLBuffer.swift` — the three `text` overloads call
  the shared escaper in XML mode through one private helper (so the
  overloads cannot drift); rewrite the type doc comment's "five-character
  escaper … well-formed XML" sentences so they are true: five escapes plus
  U+FFFD for the 29 forbidden C0 controls and U+FFFE/U+FFFF, the Builder
  analogue (`Builder::XChar.encode`), what `raw(StaticString)` does *not*
  promise (author literals are verbatim), and the two Builder divergences
  (no CP1252 transliteration; quotes escaped in text).
- `Tests/CumulusViewTests/XMLBufferTests.swift` — new cases (Test Strategy).
  Existing cases stay as written.
- `Tests/CumulusViewTests/XMLWellFormedness.swift` (new) — one small
  test-support helper wrapping `XMLParser` (`Foundation`; `FoundationXML`
  behind `#if canImport(FoundationXML)`), shared by the two suites below.
- `Tests/CumulusViewTests/CompiledGoldenTests.swift` — one new case in the
  existing suite `"Compiled goldens render: XML and text"`
  (`CompiledNonHTMLGoldenRenderTests`): the compiled `XmlFeed` golden with
  control characters in a title renders the substitute and parses. No
  existing case changes; no golden file changes (the compiler emits the same
  `buffer.text(…)`).
- `docs/adr/0022-xml-buffer-replaces-forbidden-characters.md` (new) — the
  extends-0012 record described above.
- `.claude/skills/cumulus-conventions/SKILL.md` — the Non-HTML section's
  bullet at line 241 ("In XML, `{ }` escapes with the HTML five-entity
  escaper (well-formed XML).") states the substitution and that `.txt` and
  literals are untouched.
- `docs/issues/m1/README.md` — tick the #179 box (line 140) in the same PR
  and correct its "(Builder substitutes `*`)" to U+FFFD.
- `.claude/agent-memory/…` — only if the implementer/reviewer agents record
  notes; agent memory is versioned on purpose, stage explicit paths.

Not touched: `Package.swift` (no dependency — see Test Strategy),
`Sources/CumulusView/TextBuffer.swift`, anything under
`Sources/CumulusTemplates`, `Tests/CumulusTemplatesTests/Goldens/**`,
`Tests/CumulusViewTests/HTMLBufferTests.swift`,
`docs/adr/0012-xml-and-text-templates.md`, anything in prose-swift.

## Order of Operations

0. **Gate.** Confirm the issue has been amended to U+FFFD (or that `*` was
   explicitly chosen — then apply the swap described in Understanding and
   stop treating Builder output as the expected value). `git fetch` and
   rebase on `origin/master`; `ls docs/adr` to confirm 0022 is still free.
1. **Re-run the replay command** from Understanding. Its first line must
   read `replacement U+FFFD` and its last
   `<title>ctl\u{FFFD}x\u{FFFD}y\u{FFFD}z</title>`. If the output differs
   from the block quoted above, stop and report — the plan's table is stale.
   Keep the output for the PR body.
2. **Write the failing tests first** (`XMLBufferTests` additions, the helper
   file, the `XmlFeed` case). Confirm they fail for the right reason on the
   unmodified runtime: raw control bytes in `content`, and the parser helper
   returning `false`. The helper's negative control (below) must pass
   already at this step — it proves the parser check has teeth.
3. **Add the mode to the shared scanner** in `HTMLBuffer.swift`. Facts the
   implementation rests on:
   - Every forbidden C0 control is a single UTF-8 byte: `0x00…0x08`, `0x0B`,
     `0x0C`, `0x0E…0x1F`. `0x09`, `0x0A`, `0x0D` and `0x7F` are not in the
     set. In XML mode each is replaced by the three bytes `EF BF BD`, using
     the scanner's existing flush-run-then-append shape.
   - U+FFFE is `EF BF BE` and U+FFFF is `EF BF BF`; they are the only
     scalars whose encoding is lead byte `EF`, then `BF`, then `BE`/`BF`.
     Continuation bytes are `80…BF`, so `EF` only ever appears as a lead
     byte and anchoring on it cannot match inside another scalar (U+1FFFE is
     `F0 9F BF BE` and must not match). The input is a `String`'s UTF-8, so
     two bytes follow a lead `EF`; bounds-check the look-ahead anyway.
   - In HTML mode none of these bytes is special: the mode check guards the
     new arms only, so the bytes HTML produces cannot change.
   - Keep the mode an internal detail of CumulusView (a `Bool` or a small
     internal enum; no `public`/`package` spelling). Pass it explicitly at
     every call site rather than defaulting it, so a future caller has to
     choose.
4. **Switch `XMLBuffer.text`** to XML mode via one private helper; update
   both doc comments. Step-2 tests go green; run the whole
   `CumulusViewTests` target to see `HTMLBuffer*` suites green and
   unmodified (`git diff --stat -- Tests/CumulusViewTests/HTMLBufferTests.swift`
   prints nothing).
5. **Mutant check** (do it, revert it, say so in the PR body): (a) make the
   HTML call sites pass XML mode — the "HTMLBuffer is unchanged" case must
   fail; (b) drop the `0x0B` or `0x1F` arm — a boundary row must fail;
   (c) loosen the `EF BF BE/BF` test to match any `EF BF xx` — the U+FFFD /
   U+FFFC rows must fail.
6. **Write ADR 0022.** Content: the corrected claim; the substitute and the
   31 code points; "matches builder 3.3.0 on Ruby 3.4.4" with the replay
   command and its output; the two divergences (CP1252 not copied; quotes
   escaped in text); the scope fence (`raw` literals, `TextBuffer`,
   attribute-value newline normalisation are not covered); the tests that
   pin it, by suite and case name; "Nothing else in 0012 changes."
7. **Skill and ledger**: edit the SKILL.md bullet; tick and correct the M1
   README line.
8. **Linux proof** (CI is disabled): run the view tests in a
   `swift:6.2-noble` container on its native filesystem, e.g. after
   `git add -A`:
   `git archive "$(git write-tree)" | docker run --rm -i swift:6.2-noble bash -c 'mkdir /w && tar -xf - -C /w && cd /w && swift test --filter CumulusViewTests'`.
   A cold build takes several minutes. The macro plugin's "Internal Error …
   Corrupted JSON" line is the harmless one from ADR 0017.
9. `bin/check`; state the result, the replay output, the mutant results, the
   Linux run and the U+FFFE/U+FFFF decision (linking ADR 0022) in the PR
   body. Commit message body names M1.

## Test Strategy

All Swift Testing. No Mongo, no goldens regenerated, no generator change.

**`XMLBufferTests` (suite `"XMLBuffer"`, `Tests/CumulusViewTests/XMLBufferTests.swift`)** — add:

- *Per-range, parameterised over all 29 forbidden C0 code points* (generate
  the list from the ranges `0x00…0x08`, `[0x0B, 0x0C]`, `0x0E…0x1F`; assert
  the list has 29 entries): `text("a" + scalar + "b")` yields
  `"a\u{FFFD}b"`.
- *Boundaries, as an explicit table*: U+0008 → replaced, U+0009 kept;
  U+000A kept; U+000B → replaced; U+000C → replaced; U+000D kept;
  U+000E → replaced; U+001F → replaced, U+0020 kept; U+007F kept.
- *Noncharacters*: U+FFFE → U+FFFD; U+FFFF → U+FFFD; and unchanged:
  U+FFFD, U+FFFC, U+FFBE, U+EFBE, U+FDD0, U+1FFFE, U+1FFFF, U+10FFFF,
  U+0080, U+0085, U+009F (the last three pin "no CP1252 transliteration").
- *All three overloads*: the same forbidden-bearing value through
  `text(String)`, `text(String?)` (and `nil` still renders nothing) and
  `text(some CustomStringConvertible)` (a local type whose `description`
  contains U+000B, and a `Substring`).
- *Mixed with escapable text and multi-byte neighbours*: e.g.
  `"é\u{0B}<a&\u{00}\"'\u{1F}😀\u{FFFE}日"` → the five entities, three/four
  U+FFFD, non-ASCII intact; adjacent forbidden characters (`"\u{01}\u{02}"`),
  forbidden at index 0 and at the end, a string that is only U+FFFF, and an
  input longer than `HTMLBuffer.defaultCapacity`.
- *Bridged strings* (`#if canImport(Darwin)`, beside the existing
  `bridgedNonASCIIStringEscapes`): `NSString(string: "日本\u{0B}語\u{FFFE}&")
  as String` gives the same bytes as the native string — the non-contiguous
  fallback path takes the same mode.
- *The Builder pin*: `text("ctl\u{0B}x\u{00}y\u{1F}z")` equals
  `"ctl\u{FFFD}x\u{FFFD}y\u{FFFD}z"`, with a comment naming builder 3.3.0 /
  Ruby 3.4.4 and pointing at ADR 0022 for the replay command (the gems are
  not a test dependency; the expected string is the replayed value, the
  transcript lives in the PR body and the ADR).
- *HTMLBuffer is unchanged* (lives here so `HTMLBufferTests.swift` stays
  unmodified): for a string containing every one of the 31 code points plus
  the five escapables, `HTMLBuffer.escape` and `HTMLBuffer().text` emit the
  controls and U+FFFE/U+FFFF byte-for-byte and only the five entities
  differ from the input. This is the pin mutant (a) kills.
- *`raw` stays verbatim*: a `StaticString` literal containing `\u{0B}`
  reaches `content` unchanged (documents the fence; it is the author's
  literal).
- *Well-formedness*: a document assembled from `raw` literals plus `text` of
  a value holding all 31 forbidden code points and the five escapables, in
  **element text and in a quoted attribute value**, parses. **Negative
  control**: the same document with the raw value spliced in as *element
  text* does not parse — must be element text, see Risks.

The existing `escapesTheFiveEntitiesLikeHTMLBuffer` and
`bridgedNonASCIIStringEscapes` cases keep asserting
`XMLBuffer.content == HTMLBuffer.escape(input)`; that stays true because
their inputs hold no forbidden code point. They are not edited.

**`CompiledNonHTMLGoldenRenderTests` (suite `"Compiled goldens render: XML
and text"`)** — one new case: `XmlFeed` (the compiled `xml-feed` golden;
constructor shape as in `feedRendersFromItsProlog`) with a post titled
`"ctl\u{0B}x\u{00}y\u{1F}z"` and a tag whose `name` holds U+FFFE (it lands in
an attribute) renders `<title>ctl\u{FFFD}x\u{FFFD}y\u{FFFD}z</title>`,
contains no forbidden scalar anywhere in `renderedXML()`, and the whole
document parses. This is the issue's "title … renders … and the document
parses" pin, end to end through generated code.

**The parser helper** (`XMLWellFormedness.swift`): a synchronous function
`String -> Bool` returning `XMLParser(data:).parse()` — assert on `parse()`
only, no delegate, no `parserError` text (wording differs by platform).
`import Foundation`, then `#if canImport(FoundationXML)` / `import
FoundationXML` / `#endif`, the spelling prose-swift's
`Tests/AppTests/FeedTests.swift` already uses. `XMLParser` is not
`Sendable`; create and use it inside the one function. **No `Package.swift`
change and no new dependency:** `FoundationXML` is a module of the Linux
toolchain's Foundation, not a package — verified while planning by
compiling and running a probe with bare `swiftc` in `swift:6.2-noble`.

**Comparison with real Builder**: step 1's replay, re-run by the build
stage, output pasted in the PR body and quoted in ADR 0022. Byte equality
with Builder is claimed only for quote-free inputs (Understanding item 4).

Existing tests/goldens that change: none. `bin/check` must pass.

## Non-Goals

- `*` versus U+FFFD is not the implementer's decision (see the blocking note).
- No CP1252 transliteration of U+0080–U+009F, and no replacement of U+007F,
  C1 controls or other noncharacters: Builder leaves or re-maps them for
  reasons unrelated to well-formedness, and XML 1.0 allows them.
- No change to `TextBuffer`, to `XMLBuffer.raw(StaticString)`, or to
  `HTMLBuffer`'s output or public surface (`escape(_:)` keeps its
  behaviour — HTML's own control-character rules are a different question
  nobody has asked).
- No second escaper, pre-scrub pass, `String`-level `replacingOccurrences`,
  or Unicode-scalar iteration; no public "XML escape" static function; no
  `SafeXML`, `raw(String)` or CDATA output.
- No Builder-style `&#10;` / `&#13;` for line breaks in attribute values
  (a raw LF/CR/tab in an attribute is well-formed; parsers normalise it to a
  space). If the port ever shows a need, that is a separate gap issue.
- No validation of element or attribute names, no Unicode normalisation, no
  compile-time diagnostic for control characters in template literals.
- No edit to ADR 0012, no golden regeneration, no template-compiler or
  plugin change, no `Package.swift` change.
- No app-side scrub or test in prose-swift, and no `xmllint` run over the
  export (that is #127).
- No benchmark harness for the escaper (none exists in the repo).

## Risks

- **The gate decision.** Until the issue is amended the acceptance criteria
  are unsatisfiable together. Everything else in this plan is independent
  of the choice except one constant, the expected strings, the doc wording
  and ADR 0022's framing.
- **Linux `XMLParser` is lenient in attribute values.** Probed while
  planning (`swift:6.2-noble`, `FoundationXML`): raw U+0001–U+001F, U+FFFE
  and U+FFFF inside an *attribute value* parse as `true` on Linux but
  `false` on macOS; in *element text* both platforms reject all 31 (and
  U+0000 is rejected everywhere). Both accept U+FFFD, U+007F, C1 controls
  and the other noncharacters. So a negative control written against an
  attribute passes on macOS and fails on Linux — put negative controls in
  element text only. Positive assertions are safe in both positions.
- **Hot path.** The scanner is on every HTML render. The mode is
  loop-invariant and guards only the new arms, so the cost should be noise,
  but nothing in the repo measures it. If the implementer wants certainty,
  a scratch timing of `HTMLBuffer.escape` before/after is enough; do not add
  a benchmark target.
- **Look-ahead on `EF`.** The only place the scanner reads beyond the
  current byte. A sloppy match (`EF BF xx`, or matching `BF BE` without the
  lead byte) silently corrupts U+FFF0–U+FFFD or supplementary-plane text;
  the unchanged-rows table and mutant (c) exist for that.
- **Byte growth.** One input byte can become three; storage is a growable
  array, so only the comment "appends clean runs" needs to stay accurate.
- **`*` in old notes.** `docs/issues/m1/README.md` and the issue body say
  `*`; the README line is corrected in this PR, the issue body by the gate.
- **Replay environment.** The command depends on the local rbenv Ruby 3.4.4
  and the bundle in `prose-rails` (not a git repo). If `bundle exec` fails,
  `gem "builder", "3.3.0"` + `require "builder"` under plain `ruby` gives
  the same result (verified).

## Complexity Assessment

low — agreed with the label for the implementation: one mode parameter and
three `switch` arms in a single private function, three call-site edits, and
tests plus a short extends-ADR; no API, compiler, golden, plugin or
dependency change. The one thing that was not "low" was the issue's premise
(`*`), which needs a decision at the gate rather than engineering.
