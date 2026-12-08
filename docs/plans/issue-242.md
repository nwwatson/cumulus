# Issue #242: Testing: TestBrowser.decodeReferences misses a reference followed by a combining mark

## Understanding

`TestBrowser.decodeReferences` (`Sources/CumulusTesting/TestBrowser.swift`,
lines 92-112) decodes the five character references `HTMLBuffer.escape`
writes (`&amp;` `&lt;` `&gt;` `&quot;` `&#39;`). It walks `Character`s:
`rest.firstIndex(of: "&")`, `rest.hasPrefix("&amp;")`, `rest.dropFirst(n)`.
A combining mark after a reference joins the reference's `;` into one
grapheme, so `hasPrefix` is false, the `else` arm emits a bare `&`, and the
reference stays encoded.

The function has two callers, both inside CumulusTesting:

- `TestBrowser.metaToken(in:)` — the form token from `<meta name="csrf-token">`.
- `decoded(_:)` in `Sources/CumulusTesting/RenderedForm.swift` (line 233) —
  every attribute value, textarea value and option text `RenderedForm` reads.
  `RenderedForm`'s own scanner already works on UTF-8 bytes; it turns the
  bytes into a `String` only to call this function.

The fix is to make the body of `decodeReferences` compare UTF-8 bytes. Every
byte of the five references is below 0x80 and every byte of a multi-byte
scalar is 0x80 or above, so a byte scan can never split a scalar or be
fooled by what follows a reference. `HTMLBuffer.appendEscaped`
(`Sources/CumulusView/HTMLBuffer.swift`) records the same argument for the
escaper.

Probed while planning, with a standalone copy of the current function and a
byte-scanning replacement, on Swift 6.4.2 (macOS) and 6.2.4
(`swift:6.2-noble`), with identical results on both. Results were compared
as `Array(x.utf8)`:

| input | current function | byte scan |
|---|---|---|
| `a&amp;\u{301}b`, `a&lt;\u{301}b`, `a&gt;\u{301}b`, `a&quot;\u{301}b`, `a&#39;\u{301}b` | wrong (reference left encoded) | right |
| `&amp;\u{200D}` (zero-width joiner), `&amp;\u{FE0F}` (variation selector) | wrong | right |
| `&\u{301}amp;` (mark on the ampersand: not a reference) | unchanged, right | unchanged, right |
| `x\u{301}&amp;` (mark before the reference) | right | right |
| `&amp;lt;&nbsp;&#x27;` → `&lt;&nbsp;&#x27;`, `&amp;amp;` → `&amp;` | right | right |
| `&`, `&am`, empty string, `é&amp;日本😀`, `a\r\n&amp;` | right | right |

So the bug is wider than U+0301: any scalar that extends the preceding
grapheme triggers it. The byte scan changes no output the current function
gets right.

One thing the issue does not cover, found by the same probe:
`metaToken(in:)` is also `Character`-based. A token that *starts* with a
combining mark (`content="\u{301}tok"`) makes `html.range(of: metaOpening)`
return nil, so the token is not read at all. This plan does not fix it (see
Non-Goals): real tokens are base64url, the issue's criteria name
`decodeReferences` only, and the failure is loud. It does not get in the way
of the new tests: with the mark *after* a reference, the opening and the
closing quote are both found today (probed).

## Milestone

M2 (epic #19, "write and publish a post through the Swift admin"). The
Prose need is the admin post form round-trip tests (#211, then #213 and
#218): `RenderedForm` reads a rendered edit form back, and a post title or
body may hold any text an author types, including `&`, `<` or a quote
followed by an accent. The ledger line is under #211 in
`docs/issues/m2/README.md`.

## ADR Coverage

No new API surface. `decodeReferences` is an internal `static func`; its
name, parameter and return type stay as they are. ADR 0032 decision 1
(`TestBrowser`) and ADR 0028 (`RenderedForm`) already cover the two public
types, and neither changes. No ADR is edited.

## Files to Touch

- `Sources/CumulusTesting/TestBrowser.swift` — rewrite the body of
  `decodeReferences(_:)` to scan `text.utf8`, and extend its doc comment
  with the reason. Nothing else in the file changes.
- `Tests/CumulusCoreTests/TestBrowserTests.swift` — one new parameterised
  test: each of the five escaped characters followed by a combining mark,
  written by `RenderContext` and read back through `absorb`.
- `Tests/CumulusCoreTests/RenderedFormTests.swift` — one new test beside
  `scansBytes` (under `// MARK: Bytes`): the same five references, each
  followed by a combining mark, in an attribute value and in a textarea.
- `docs/issues/m2/README.md` — tick the `#242` box (line 118).
- `docs/plans/issue-242.md` — this plan.

`Sources/CumulusTesting/RenderedForm.swift` is not touched: `decoded(_:)`
keeps calling `TestBrowser.decodeReferences` with the same signature.

## Order of Operations

1. `git fetch origin && git rebase origin/master` (this plan was written
   against `276ca2f`). Confirm `decodeReferences` still has the two callers
   named above: `grep -rn decodeReferences Sources Tests`.
2. Write the two new tests (see Test Strategy) and run
   `swift test --filter TestBrowserTests` and
   `swift test --filter RenderedFormTests`. Both new tests must fail on
   every argument, and every existing case must pass. If a new test passes
   before the fix, it does not reach the bug; fix the test before going on.
3. Rewrite the body of `decodeReferences` in
   `Sources/CumulusTesting/TestBrowser.swift`:
   - Keep `static func decodeReferences(_ text: Substring) -> String`.
   - Hold the five references as UTF-8 byte sequences paired with the one
     ASCII byte each decodes to (`&` 0x26, `<` 0x3C, `>` 0x3E, `"` 0x22,
     `'` 0x27).
   - Walk `text.utf8` once, left to right, building a `[UInt8]`. At a 0x26
     byte, if the remaining bytes start with one of the five sequences,
     append its decoded byte and skip the whole sequence; otherwise append
     the byte and move one byte on. Decoded output is never scanned again,
     which is what keeps `&amp;lt;` as `&lt;`.
   - Return `String(decoding: bytes, as: UTF8.self)`.
   - No `Character`, `hasPrefix` on a `String`/`Substring`, or
     `firstIndex(of:)` with a `Character` may remain in the function.
   - Doc comment: keep the existing sentence and add that the scan is over
     UTF-8 bytes because a combining mark after a reference joins its `;`
     into one `Character`, and that this is safe because every byte looked
     for is below 0x80 (same reasoning as `HTMLBuffer`'s escaper).
4. Run the two suites again: all cases pass, new and old.
5. Run `swift format --in-place` on the three Swift files (line length is
   110), then `bin/check`. State its result in the PR body.
6. Tick `#242` in `docs/issues/m2/README.md` in the same commit.
7. Commit: imperative subject; the body says it serves M2 (epic #19). PR
   body: `Closes #242`, the `bin/check` result, and one line saying
   `metaToken`'s own `Character` scan is left alone (see Non-Goals).

## Test Strategy

Swift Testing, in the two existing suites. Neither test file uses
`@testable import`; the function is internal, so both tests go through the
public paths that call it. That also proves both callers.

**`TestBrowserTests` (suite "TestBrowser") — new test**, modelled on the
existing `roundTripWithRenderContext`:

- Name along the lines of "a reference followed by a combining mark is
  decoded".
- Arguments: the five characters Cumulus escapes — `&`, `<`, `>`, `"`,
  `'` — crossed with the marks U+0301 (the issue's example, required by the
  acceptance criteria) and U+200D (probed: fails today for the same reason).
- Body: token = `"a" + character + mark + "b"`; render
  `RenderContext(csrfToken: token).csrfMetaTags.value` (the real writer, so
  the test does not hand-write the escaping); `absorb` it; compare
  `Array(browser.formToken?.utf8 ?? "".utf8)` with `Array(token.utf8)`.
- Compare UTF-8 bytes, not `String ==`. `String ==` uses canonical
  equivalence (`"e\u{301}" == "\u{E9}"` is true), and the existing byte
  test `scansBytes` sets the idiom.

**`RenderedFormTests` — new test** under `// MARK: Bytes`, next to
`scansBytes`:

- One form with hand-written HTML: an `<input>` whose `value` holds all five
  references, each followed by U+0301, and a `<textarea>` holding the same
  text. Include the issue's own example (`a&amp;\u{301}b` reading back as
  `a&\u{301}b`).
- Assert `form["…"]` for both controls, comparing UTF-8 bytes with the
  expected decoded string.
- Use `"\u{301}"` escapes in a normal string literal, as `scansBytes` does,
  so the mark is visible in the source.

**Existing tests.** No existing test or golden changes. These must still
pass unedited, and they pin the behaviour the rewrite must keep:
`TestBrowserTests.referencesDecoded` (all five in one value),
`TestBrowserTests.roundTripWithRenderContext` (including the token
`&amp;"<>'`), and `RenderedFormTests.referencesDecodeOnce`
(`&amp;lt;&nbsp;&#x27;` → `&lt;&nbsp;&#x27;`: single pass, and references
Cumulus never writes are left alone).

**Red first.** Step 2 is the proof the new tests reach the bug. The planning
probe showed the current function returns the wrong bytes for all five
references with U+0301 and for `&amp;` with U+200D, on both toolchains.

**Linux.** No container run is required for this change: the planning probe
ran the byte scan on 6.2.4 in `swift:6.2-noble` with the same results as
macOS, and the change uses only `String.UTF8View` and `[UInt8]`. No Mongo is
involved; nothing here skips.

## Non-Goals

- Do not fix `metaToken(in:)`'s `Character`-based search (a token starting
  with a combining mark is not found). It is outside the issue's criteria
  and cannot happen with a real token. If the reviewer wants it, file a
  follow-up issue under #211 in the M2 ledger; do not fold it in.
- Do not change `decodeReferences`'s signature to take bytes, and do not
  edit `RenderedForm.swift`. Removing the bytes → `String` → bytes round
  trip in `decoded(_:)` is a tidy-up nobody asked for.
- Do not decode anything beyond the five references: no other named
  entities, no numeric references other than `&#39;`, no `&#x27;`, no
  references without a trailing `;`, no upper-case spellings. The issue
  rules this out and `referencesDecodeOnce` pins it.
- Do not move the decoder into CumulusView or share a table with
  `HTMLBuffer`. The change stays in CumulusTesting and its tests.
- Do not make the function `public` or `package`, and do not add
  `@testable import` to the test files to call it directly.
- Do not touch the cookie parsing in `absorb` (`header.prefix`,
  `split(separator: ";")`); it is `Character`-based too but is not this
  issue.
- Do not add a fixture-app round trip (`Tests/CumulusFixturesTests`) or
  change any scaffold golden.
- No docs change other than the ledger tick and this plan. No ADR edit.

## Risks

- **A test that passes for the wrong reason.** If the expected string were
  built by running the input through the decoder, or compared with a
  normalising equality, the test could pass before the fix. Step 2 (red
  first) and byte comparison guard against both.
- **Source encoding of marks.** A literal combining mark typed into a test
  file can be normalised or dropped by an editor or by review tooling. Write
  marks as `\u{…}` escapes only.
- **swift-format.** `bin/check` lints with `--strict`; the parameterised
  argument list and the HTML literal must fit in 110 columns. Run the
  formatter rather than hand-wrapping.
- **Invalid UTF-8.** Not a new risk: the input is already a `Substring`, so
  it is valid UTF-8, and the scan copies every non-reference byte through
  unchanged.
- Nothing else depends on the function: generated apps and scaffold goldens
  reach it only through `TestBrowser` and `RenderedForm`, whose output for
  every input the current function handles correctly is unchanged (probe
  table above).

## Complexity Assessment

low — one function body in one source file plus two tests; no API, ADR,
golden, Mongo or generator involvement, and the replacement algorithm was
probed on both toolchains.
