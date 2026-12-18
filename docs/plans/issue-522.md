# Issue #522: Docs: Request.form doc comment still says Drafts can't hold arrays

## Understanding

The doc comment on `Request.form(_:)` ends its rules with "The Draft must be
flat: no nested `post[title]` keys and no arrays." (The issue says line 57;
on master it is `Sources/CumulusCore/Forms/Request+Form.swift:61`.) The "no
arrays" half is false. The issue asks for a comment-only fix: say that
repeated `key[]` fields decode into arrays, and that nesting is still not
supported.

What the decoder does for arrays, and how each fact is known:

| Fact | How it is known |
|---|---|
| `tags[]=a&tags[]=c` decodes into `var tags: [String]` as `["a", "c"]`, in the order sent | pinned: `FormDecodingTests.swift:176` |
| An optional array reads the same way (`aliases[]=…` into `[String]?`) | pinned: `FormDecodingTests.swift:177` |
| With no `tags[]` sent, `[String]` is empty and `[String]?` is `nil` | pinned: every `decodes(…)` row starts from `DecodingDraft.base`, whose body has neither field and whose value has `tags: []`, `aliases: nil` |
| A string element has `\r\n` turned into `\n` | pinned: the same two rows (`a%0D%0Ab`) |
| Elements go through the same per-value rules as a field (`decodeValue` in `FormDecoder.swift`: `String`, strict `Decimal`, scalars, anything else through its own decoder), except that a blank element is never `nil` | read in `FormDecoder.swift` (`Unkeyed`); not pinned for types other than `String` |
| A repeated bare key (`tags=a&tags=c`) also fills an array | read in Vapor 4.122.1 `URLEncodedFormDecoder.swift:311-349`; not pinned, not run |
| A raw `,` or `\|` inside an array value splits it into two elements (Vapor's default `arraySeparators`, which `FormDecoder` does not change). A browser form and `URLSearchParams` percent-encode both characters, and an encoded one does not split, so only a hand-built body sees this | read in Vapor `URLEncodedFormDecoder.swift:354-359`; not pinned, not run |
| Indexed keys with a struct element, `links[0][title]=x` into `[Link]`, decode | pinned: `FormDecodingTests.swift:178-180` |
| Multipart: a text part named `tags[]` takes the same path. `MultipartBody.urlEncodedText` percent-encodes the name to `tags%5B%5D`, and Vapor's `parseKey` percent-decodes before it splits on `[` | read in `MultipartBody.swift:70-91` and Vapor `URLEncodedFormParser.swift:30-45`; no test sends a multipart array |

**The interpretation planned against:** the new comment states only the
pinned facts. It documents the `key[]` spelling (the one the ports use:
`ids[]` in #446, `post_ids[]` in ADR 0070 decision 9) and says nothing about
the bare repeated key, the separator split, or indexed keys. Those are
Vapor behaviours no test holds, and a doc comment is a promise.

**"Nesting is not supported" must not become "nesting is refused".** The
decoder does not reject a nested key: the `links[0][title]` row above
decodes, and a `post[title]` key under a struct field would very likely
decode too (the forwarding decoder rewraps Vapor's nested containers). ADR
0027 decision 3 says form names are flat; that is a convention the
framework's forms, `RenderedForm` and the docs follow, not a check. The
replacement text says "not supported" and gives no status code for it.

Other places that could repeat the stale claim were searched (grep for "no
arrays", "must be flat", "flat" near "Draft", over `Sources`, `Tests`,
`docs`, `.claude/skills`, the READMEs and the app template). Line 61 is the
only one. The other mentions say only "flat" and stay true:
`Request+Form.swift:4`, `FormDecoder.swift:4` (whose comment already lists
arrays among the types it reads), ADR 0027 decision 3 ("Names are flat")
and ADR 0028.

## Milestone

M5 (epic #22). The need: the #444 and #446 ports and ADR 0070 decision 9
(`location=…&ids[]=…` in the navigation reorder, `post_ids[]` in #472's
reading list) all rely on `req.form` reading an array, and the comment an
app developer reads says it cannot.

## ADR Coverage

No new API surface. The behaviour exists and is pinned; ADR 0027 decision 3
(flat names) and ADR 0070 decision 9 (arrays decode) already cover it. No
ADR is edited.

## Files to Touch

- `Sources/CumulusCore/Forms/Request+Form.swift` — replace the one stale
  sentence at line 61 with the paragraph below.
- `docs/issues/m5/README.md` — tick `#522` (line 439).

## Order of Operations

1. In `Sources/CumulusCore/Forms/Request+Form.swift`, replace exactly this
   line:

   ```swift
       /// The Draft must be flat: no nested `post[title]` keys and no arrays.
   ```

   with exactly these six lines (same indentation, and the line that
   follows, "Routes registered through…", stays where it is):

   ```swift
       /// A field declared as an array reads the repeated `key[]` fields, one
       /// element each, in the order sent: `tags[]=a&tags[]=c` is `["a", "c"]`
       /// for `var tags: [String]`. When no `tags[]` is sent, a `[String]` is
       /// empty and a `[String]?` is `nil`. Apart from that the Draft is flat
       /// (ADR 0027 decision 3): a field is named `title`, not `post[title]`,
       /// and nested keys are not supported.
   ```

   Then add one line of `///` between this paragraph and "Routes registered
   through…", so the body-size text starts its own paragraph instead of
   running on from "not supported.".

2. Tick `#522` in `docs/issues/m5/README.md`.

3. Run `bin/check` (format lint, build, tests) and state the result in the
   PR body. No generator changed, so the generator-build run is not needed.

## Test Strategy

No test is added or changed: this is a comment, and each sentence of the new
text is already pinned by `FormDecodingTests` ("a body decodes to its Draft
or to its FormError"), rows at lines 176-177 for the `key[]` reading and its
order, and `DecodingDraft.base` for the absent-array values. The PR body
should cite those rows. `bin/check` proves the file still formats and
builds.

## Non-Goals

- Do not document the bare repeated key, the `,` / `|` split or indexed
  `links[0][title]` keys. They are unpinned or internal; see Understanding.
- Do not add test rows for them, and do not set `arraySeparators: []` on the
  decoder. If the separator split is judged a fault (an `ids[]` value from a
  non-browser client containing a raw comma becomes two elements), that is
  its own issue with its own test; suggest it in the PR body, do not fix it
  here.
- Do not write that a nested key is refused or is a 400.
- Do not edit ADR 0027, ADR 0028 or ADR 0070, the `FormDecoder` type
  comment, or the first line of this doc comment ("a flat `Decodable`
  Draft"). They are not wrong.
- Do not touch `.claude/skills/cumulus-conventions/SKILL.md`; it does not
  carry the stale claim.

## Risks

- The bullet above the new paragraph says a multipart body's text parts
  "follow every rule below". With the new paragraph below it, that sentence
  now covers arrays in multipart forms too. By reading the code this is
  true (see the table), but no test sends one. If the implementer or the
  reviewer wants it proved, a throwaway test in `Tests/CumulusCoreTests`
  run with `swift test --filter <SuiteTypeName>` and deleted afterwards
  settles it in under a minute. If it fails, that is a framework fault to
  file, not a reason to reword the comment.
- None otherwise: no code path changes.

## Complexity Assessment

low — one doc-comment sentence replaced by a paragraph whose every claim an
existing test already pins.
