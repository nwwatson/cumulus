# Review: Issue #66 / PR #88

Branch `issue-66-isoptional-parenthesised-optional-miss`, one commit (`395a39d`) over `master`.

## Acceptance Criteria
- [x] `(User?)` is added to `TemplateProp.isOptional`'s enumerated miss list, or the detection is extended to cover it. It is documented, not extended. `Sources/CumulusTemplates/TemplateProp.swift:44-47` adds one bullet naming both spellings from the originating review line (`docs/reviews/issue-35-pr-63-round-2.md:132`): `(User?)` and `(Optional<User>)`. The stated reason ("ends in `)`, neither `?` nor `>`") matches what `isOptional(_:)` does at lines 215-219. `isOptional`'s behaviour is untouched, as the "Out of scope: the contract itself" fence requires.
- [x] A `TemplatePropTests` row pins whichever was chosen. `Tests/CumulusTemplatesTests/TemplatePropTests.swift:104-105` adds `("(User?)", false)` and `("(Optional<User>)", false)` to `optionalityIsDecidedTextually`. The test runs 17 rows, and all pass. The rows assert the current `false`, so a later "helpful" paren-peel would trip them. They also go through `parseList`, so `parsed.count == 1` proves the splitter handles the parentheses. The doc list and the test table still correspond one to one, following the idiom #35 set.

Also verified:
- `bin/check` → Gate passed (53 tests, 8 suites), matching the PR body.
- `swift format lint --strict` is clean on both files.
- The two >100-column lines in `TemplateProp.swift` (153, 172) predate this PR and are outside the diff.
- `docs/issues/m0/README.md` ticks #66 in the same commit, as CLAUDE.md requires.

## Blocking
None.

## Should Fix
None.

## Nits
- `TemplateProp.swift:46-47`: "and that is a Swift type parser" overstates the case slightly. `indexOfTopLevel` already tracks paren depth, so checking that the outer parens enclose the whole string with no top-level `,` would take about 10 lines, not a type parser. The doc's conclusion still holds under the #35 fence, because any change to the return value is a contract change. This is a wording issue only; "a contract change under a new issue" would be more accurate. Not worth a round-trip on its own.

## Summary
No Blocking findings. PR #88 meets both acceptance criteria of #66, covers both spellings from the review line even though the issue body names only one, and changes no behaviour. The local gate passes, and the PR can merge as-is.
