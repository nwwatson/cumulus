---
name: cumulus-doc-contract-review
description: How to review "record the contract in a doc" chore PRs (PR #79 / #57 and ADR-transcription PR #92 / #71 pattern) — byte-level literal diff recipe, citation resolution, negative-claim probing, the AC-on-another-open-issue problem, and the Closes-before-hand-off ordering trap
metadata:
  type: project
---

PR #79 (#57, `docs/cli/dev-output.md`) was clean; the pattern will recur
for every "hand X's strings/numbers to issue #N" chore.

**Verify literals mechanically, not by eye.** Python: extract every
backtick span from the doc, compare against the source string literals
with interpolations substituted (`\(elapsed)` → `<N.N>s`), and print the
non-ASCII code points on both sides (`unicodedata.name`). The repo's
printed strings carry U+2014 and U+2026, so "matches" must mean the same
code point, not a lookalike. Reassemble `+`-concatenated literals
(`DevRunner.startTailwind`) before comparing. Rounding claims about
`DevLoop.format`: compile the function standalone in the scratchpad and
feed boundary values (`.milliseconds(350)`, `1_050`, `1_999`).

**ADR-transcription PRs (#92 for #71, "extends 0004"):** resolve every
cited `Suite.test` with `grep -rn "func <name>\b" Tests` — the ADR cites
`@Suite("Codegen children")`'s *struct* name (`CodegenChildrenTests`),
which lives inside `CodegenTests.swift`, not in a file of that name, and
several test names exist twice (children suite and component suite), so
resolve by suite, not by name. Then read the cited test bodies: the
prefix lists and accepted shapes the ADR enumerates must literally
appear. The part that slipped in #92 was the *negative* list ("not
reserved, no collision"): the ADR said `Slot` has no collision, while the
#43 plan's own probe table (`docs/plans/issue-43.md` "Slot | out (noted)")
recorded that it collides in the `@layout`/component `Slot { … }`
closure shape. Always re-probe negative claims with a scratch `swiftc
-typecheck` file mimicking the generated shape (stored prop named `Slot`
+ `layout.children = Slot { buffer, context in }` inside `render`), and
check each "keyword" named: `Type` is refused with a different message
("type member must not be named 'Type'"), not the keyword wording.
Bare-`Slot` probes without the closure compile fine and prove nothing.
Findings on a never-edited ADR are Blocking when the sentence is false,
because it cannot be fixed after merge.

**#92 round 2 (2026-09-24) was clean.** The recipe that settled it, and
which beats a hand-written stub: build the *real* runtime module in the
scratchpad — `swiftc -swift-version 6 -package-name cumulus -emit-module
-module-name CumulusView -parse-as-library -emit-module-path
out/CumulusView.swiftmodule Sources/CumulusView/*.swift` (without
`-package-name` it fails on `package func withUnsafeBytes`) — then run
the built `.build/debug/cumulus-template-compiler <in.html> <out.swift>
<view-path>` on one scratch template per (name × shape) and `swiftc
-typecheck -I out out/X.swift models.swift`, with `models.swift`
declaring a `Layouts.Public: Layout` and a `Card: Layout`. Six shapes
per name: bare/unused × none/`@layout`/component body. Keyword probes
(`self`, `in`, `guard`) fail at parse before module lookup, so they
verify even when the module build is broken — do not read that as
"module unnecessary" for `Slot`/`Type`/`renderedHTML`.

**Plan-deferred rules leave a permanent hole in a never-edited ADR.**
The #71 plan deliberately kept `@switch` out of the ADR (it joins arms
exactly as `@if` does, `case .switch: context = body`) and filed #91
against the *skill and a test only*. Once merged the ADR cannot gain the
clause. When a plan defers a rule the compiler already enforces, ask for
one sentence in the ADR now (the ADR already carries "probe only, not
yet pinned" bullets, so "pinned by #N when it lands" is in-form) or for
the follow-up to be widened to say the ADR omits it.

**#92 round 3 (2026-09-24) was clean; the ADR gained the `@switch`
bullet.** Verifying an "arms join" bullet takes four inline probes, not
two: disagree (`@case { title="}` / `@default { >}`), agree, agree-but-
both-in-quote (must still refuse — every path, not merely equal paths),
and a disagreeing *middle* arm (proves union over all arms, not last).
`.build/debug/cumulus-template-compiler in.html out.swift Views/X/in.html`
exits 1 with the message and `line:col` on stderr; `find Sources -newer
<binary> -name '*.swift'` empty means it is current. Note `@if` and
`@switch` join differently — `@if` without terminal `@else` unions the
entry state, `@switch` does not — so an ADR sentence saying "exactly as
`@if`" needs the "no implicit empty arm" caveat beside it, which 0008 has.

**An AC that names another open issue's behaviour cannot be met in-repo.**
"#27 asserts against the documented lines" is a criterion on #27. Grade it
"not met, not meetable here", never Blocking, and ask for the binding to
be an *AC box added to the receiving issue's body*, not just a comment —
the receiving issue's reviewer grades boxes, and comments get skipped
when it is planned. Check `gh issue view <n> --json comments` first: the
implementer may already have posted.

**`Closes #N` + "comment after merge" is an ordering trap.** The PR body's
`Closes` auto-closes the chore on merge before the plan's post-merge
hand-off comment runs, so "close #N with a comment naming the hand-off"
lands on an already-closed issue. Flag it; suggest doing the hand-off
edit before merge.

**Toolchain-version claims transcribed from an issue body are the ADR's
weakest sentences (#150 for #149, 2026-10-05).** The issue said swiftlang/
swift `f735928597` was "cherry-picked to release/6.2, so 6.2.1+"; the ADR,
commit body and PR body all repeated it. `gh api
"repos/swiftlang/swift/compare/swift-6.2.1-RELEASE...f735928597" --jq
.status` returned `diverged` (6.2.2 too); `swift-6.2.3-RELEASE` returned
`behind`, and the `sendMessage("")` line appears in
`lib/AST/PluginRegistry.cpp` only from that tag. Recipe: for every "since
version X" sentence, run the compare (status `behind` = ancestor) *and*
grep the named file at the release tags on both sides — a cherry-pick has
a different SHA, so the grep is what settles it. Blocking when the record
is never-edited. Cheap companions that were all true on #150: raw-file
diff of swift-syntax at two tags (`count == 0` early return), `curl -sL -o
/dev/null -w '%{http_code}'` on the prebuilt-manifest URLs, PR title via
`gh api repos/<o>/<r>/pulls/<n>`. Also: a "harmless log line" comment in
`ci.yml` belongs on the job that *builds* (`test-linux`), not on `lint`,
which only runs `swift format lint` — check which job a YAML comment is
attached to before accepting a "pointer note" criterion.

**"Traps with <message>" is a debug-only fact (#181 for #134, ADR 0021,
2026-11-10).** `preconditionFailure`/`precondition` print nothing under
`-O` (macOS: silent exit 133; noble 6.2.4: only the `*** Signal 5`
backtrace), and `AppTemplate/Dockerfile` builds `-c release`. A plan that
says "probed debug and -O, identical" usually probed the *string
interpolation*, not the trap. For any ADR/doc sentence quoting a trap
message, compile a 10-line replica with and without `-O` on both
toolchains (the Docker image `swift:6.2-noble` is local; ~1 min). Graded
Blocking on a never-edited ADR when unqualified; the decision itself
stood (the trap is deterministic at construction, so dev/tests hit it).
Everything else in that PR was true; the citation checks that paid off
were suite-resolved test names, the fixture's non-nil optional, a Python
byte-compare of the quoted literal, and a grep of the sibling
`prose-swift/app/models` for "no Prose pull".

**#181 round 2 (2026-11-10) was clean.** The fix reworded one ADR line
before merge (allowed: the never-edited rule binds from merge). What to
check on such a reword: `git diff <r1-sha> HEAD -- docs/adr` is one line;
each new clause against code (`AppTemplate/Dockerfile` really says
`swift build -c release`); the hedge ("expected to surface", not "will");
re-run the trap replica on both toolchains. Linux `-O -g` backtrace does
show `path(_:)` and the caller's file:line but no model/KeyPath text, so
"names neither the model nor the path" holds. Deferred doc-comment fixes
landed as a *comment* on the follow-up issue, not its body — flag as
non-blocking each time.

Related: [[cumulus-review-workflow]], [[cumulus-dev-supervisor-probes]].
