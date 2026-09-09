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

**Why:** the repo's own plans call this out ("golden churn hides real
changes"); every `expected.tokens` moves in the same commit as the behaviour
change, so the format diff must be separable from the behaviour diff.

**How to apply:** on any PR touching `GoldenCompiler.describe` or the goldens
corpus. Also check `PENDING` fixtures still hold only `PENDING` + inputs —
`GoldenRunner.checkPending` fails a PENDING fixture that pins anything, so
the invariant is machine-enforced, but confirm the PR did not delete the
marker. Related: [[cumulus-review-workflow]].
