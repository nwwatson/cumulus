---
name: cumulus-view-runtime-probes
description: What to probe on CumulusView/HTMLBuffer PRs — unverified performance claims in comments, Darwin bridged-string coverage, and the scratch-file compile-negative loop
metadata:
  type: project
---

On CumulusView PRs, the defects were in *claims*, not code: the code was
right but the comments and test docs asserted mechanisms that are not
operating. Verify every performance or coverage justification with a
replica probe before accepting it.

Confirmed instances (PR #37, `HTMLBuffer`):

- A "move `storage` into a local, leave `[]` behind, restore in `defer` to
  dodge copy-on-write" comment was unfounded — a direct
  `storage.append(contentsOf:)` inside a non-escaping closure on a
  `mutating` method keeps the same buffer (uniqueness is a runtime
  refcount, and inout capture adds no reference). Probe: a 20-line replica
  under `swiftc -O -swift-version 6` comparing `withUnsafeBufferPointer`
  base addresses before/after N appends.
- A bridged-string test claimed "Darwin `NSString`-backed strings have no
  contiguous UTF-8". False for ASCII: `NSString(string:) as String` is
  contiguous for pure-ASCII rows (tagged / 8-bit CF strings expose fast
  UTF-8); only non-ASCII rows reach the `Array(string.utf8)` fallback. A
  bridged-fallback test only covers the fallback if it has non-ASCII rows,
  and nothing fails if that stops being true.

**Why:** the buffer is the XSS boundary every generated template writes
against; a comment that mis-describes the mechanism is what the next
maintainer will "optimise" around, and a coverage claim that is accidentally
true today is a silent hole tomorrow. CLAUDE.md's "honest about gaps"
applies to comments and test docs, and the maintainer wants that graded.

**How to apply:** for `HTMLBuffer`/escaper changes, (1) grep the diff for
comments containing "copy-on-write", "allocation", "contiguous", "fast
path" and replica-probe each in the scratchpad; (2) check bridged/
non-contiguous tests have non-ASCII inputs or an explicit contiguity
assertion; (3) verify the `raw(StaticString)` fence and `text` overload
negatives with a scratch file in `Tests/CumulusViewTests` (runtime
`String`, `Substring`, interpolated literal, model struct, raw-value enum,
`String??` must all fail; `text(nil)` compiles and renders nothing), then
delete it and confirm `git status` clean. See [[cumulus-review-workflow]].
