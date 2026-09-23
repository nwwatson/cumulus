---
name: golden-review-verification
description: How to verify golden-file expectation churn in CumulusTemplates PRs — the prefix-strip diff check and the PENDING contract
metadata:
  type: project
---

When a PR changes the golden output *format* (e.g. adding a `line:col` prefix
to `expected.tokens`), verify the regeneration is honest mechanically rather
than by eye:

```
for f in $(git diff origin/master...HEAD --name-only --diff-filter=M | grep expected.tokens); do
  diff <(git show origin/master:$f) <(sed -E 's/^[0-9]+:[0-9]+ //' "$f")
done
```

A non-empty diff means a token *stream* changed under cover of a format
refresh — that is the blocking outcome to look for.

**Companion-move variant (PR #73 layouts/, PR #75 components/):** when a
companion `.html` moves into a subdirectory, only its `expected.swift` may
change and only in three places — header comment path, `struct` name,
`#sourceLocation(file:)` paths. Prove it with a normalised diff:

```
diff <(git show master:Goldens/<fx>/<stem>.expected.swift \
        | sed -E "s#<fx>/<stem>\.html#X#; s/struct <FixtureStem>/struct <Stem>/") \
     <(sed -E "s#<fx>/<dir>/<stem>\.html#X#" Goldens/<fx>/<dir>/<stem>.expected.swift)
```

plus `git diff master...HEAD -M --name-status | grep 'expected\.(tokens|ast)'`
all `R100`, and `cmp` each renamed `CompiledGoldens/<fx>.<dir>.<stem>.swift`
against its golden. Both #73 and #75 came back clean on this. Issue ACs of
the form "no `ComponentChildren*` name remains under Tests/" are over-broad
by construction — the *primary* fixture type matches the glob — so state
the companion-only reading explicitly in the AC checklist rather than
failing or hand-waving it. Container (Linux) evidence for these moves lives
only in the PR body; accept it as unverifiable-by-reviewer, as on #73.

**Why:** the repo's own plans call this out ("golden churn hides real
changes"); every `expected.tokens` moves in the same commit as the behaviour
change, so the format diff must be separable from the behaviour diff.

**How to apply:** on any PR touching `GoldenCompiler.describe` or the goldens
corpus. Also check `PENDING` fixtures still hold only `PENDING` + inputs —
`GoldenRunner.checkPending` fails a PENDING fixture that pins anything, so
the invariant is machine-enforced, but confirm the PR did not delete the
marker. Related: [[cumulus-review-workflow]].
