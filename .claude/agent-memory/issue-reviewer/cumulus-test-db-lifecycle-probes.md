---
name: cumulus-test-db-lifecycle-probes
description: Review notes for #563 (prose-swift#66 + cumulus#573, Mongo footprint of the test suite) — actor await-loop livelock, how to check footprint claims from the sampler file, what the pin test misses
metadata:
  type: project
---

#563 (prose-swift#66 `TestDatabases` + `.testDatabases` trait, cumulus#573 perf doc), reviewed 2026-12-17: no Blocking, one latent hang.

**Recurring shape worth probing: `while let t = dict[key] { await t.value }` inside an actor.**
Awaiting an already-finished `Task` does not suspend, so the loop never releases the actor and whoever was meant to clear `dict[key]` after its own `await` never runs. Livelock, CPU-bound, no failure message.
**Why:** found in `TestDatabases.begin` vs `end`; unreachable only because no two suites share a database name.
**How to apply:** for any actor that parks callers on a stored task, write a 40-line standalone replica (sleeps in place of I/O, a spin counter that exits at 1,000,000) and `swiftc -O -swift-version 6` it in the scratchpad. It is allowed under "no swift build/test" rules and answers in seconds. Then check reachability separately (here: trace every database name through `Support/*TestDatabase.swift` defaults; `extension XTests` files are the same suite).

**Checking footprint claims without a run.**
- `script/mongo-footprint --summary <file>` (prose-swift) reproduces the doc's maxima from the sampler file; the last line is the end state.
- Idle rows at the top of `<file>.stats` vs `resident=` in the first samples give the fixed gap between `docker stats` and `mem.resident` (about 325 MiB here). That is the evidence for or against a "docker stats counts kernel memory" explanation.
- After the fix the footprint scales with suite databases (about 10 MB each), not tests. See [[cumulus-fresh-db-default-probes]] for the gate-queue and per-issue Mongo port rules.

**Cited "before" figures:** verify each citation (`gh pr view <n> --json body`, `git diff <cited sha> <merge sha>` empty = same tree, session notes for container records). All held for #563.

**Pin tests that scan sources** (`everyMongoSuiteIsScoped`): file-level `contains` passes a multi-suite file with one scoped suite and a mention in a comment; non-recursive directory read. Grade by the cost of a miss (here a leftover database, so Should Fix).

**Two-PR issue again:** the cumulus PR carries `Closes` and the ledger tick while the fix is the prose-swift PR. Ask for the prose-swift merge first.
