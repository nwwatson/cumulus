# Issue #410: Gap: Model.delete(on:) doesn't report whether it removed a document, so a concurrent unlove double-decrements (for #400)

## Understanding

`Model.delete(on:)` returns `Void` and throws away `deleteOne`'s reply, so
a caller cannot tell whether this call removed the document. The loves
port (#400) needs that answer to decrement `lovesCount` only once when two
unloves arrive together.

The design is settled in `docs/adr/0067-delete-reports-removal.md`
(accepted; untracked in this worktree, with its index line already added to
`docs/adr/README.md`). Implement it exactly:

```swift
@discardableResult
public func delete(on db: Database) async throws -> Bool
```

returning `reply.deletes > 0` from MongoKitten's `DeleteReply`. A missing
document still does not throw (ADR 0026 §1), and `writeErrors` is still
ignored for the reason the existing comment gives.

The issue's Prose source is `prose-rails/app/controllers/loves_controller.rb`
(`@love&.destroy` with `counter_cache: true`); ADR 0067 quotes it and its
behaviour. Nothing more is needed from it here.

Facts checked while planning (no need to re-probe):

- Every `delete(on:` call site in `Sources/` and `Tests/` was listed.
  Only two are `try?`: `Tests/CumulusFixturesTests/ReminderFormRequestTests.swift`
  lines 40 and 41. All others are plain `try await x.delete(on: db)`
  statements, including the ones the generators emit
  (`Sources/cumulus/ScaffoldEmitter.swift` lines 112, 117, 571;
  `Sources/cumulus/AuthTemplate/app/controllers/Authentication.swift:22`;
  `AuthTemplate/app/models/Session.swift:64`;
  `AuthTemplate/Tests/AppTests/AuthTests.swift:465-466`) and the scaffold
  goldens under `Tests/CumulusCLITests/Goldens/`.
- Stub probe on Swift 6.4.2 with `-warnings-as-errors`: with
  `@discardableResult … -> Bool`, `try await m.delete(on:)` as a
  statement, inside a one-line `for` body, and as an `if` condition all
  compile clean. `try? await m.delete(on:)` fails with
  `result of 'try?' is unused`; `_ = try? await m.delete(on:)` is clean.
  ADR 0067 records the same on 6.2.
- `DeleteReply.deletes` is the server's `n`. `deleteOne(where:)` returns
  the reply without checking it; a command-level failure is thrown by the
  driver.

## Milestone

M4 (PRD §5: comment and love flows work without full page loads). Prose
need: the loves port (#400) keeps `Post.lovesCount` right when a visitor
unloves a post, matching Rails' `counter_cache`, which decrements only
after a `DELETE` that removed a row.

## ADR Coverage

ADR 0067 (`docs/adr/0067-delete-reports-removal.md`, accepted 2026-12-15,
amends 0026 §1). It covers the whole API change. No other new surface.

## Files to Touch

- `Sources/CumulusData/Model+Write.swift` — `delete(on:)` gains
  `@discardableResult` and `-> Bool`, returns `reply.deletes > 0`. Rewrite
  the doc comment: what `true` and `false` mean, that a missing document
  still does not throw, that of two concurrent deletes exactly one gets
  `true`, the Rails analogue (`destroy` plus `counter_cache`'s
  affected-row check), and "ADR 0026 §1, ADR 0067". Update the inner
  comment: the count is now read; `writeErrors` is still ignored, same
  reason.
- `Tests/CumulusDataTests/WriteIntegrationTests.swift` — assert the `Bool`
  in the two existing delete tests and add the concurrent test (see Test
  Strategy).
- `Tests/CumulusFixturesTests/ReminderFormRequestTests.swift` — lines 40
  and 41 become `_ = try? await ….delete(on: db)`. Without this the test
  target does not build (warnings are errors).
- `docs/adr/0026-odm-writes.md` — under the `delete(on:)` bullet in §1
  (around line 120) add one sub-bullet pointing to ADR 0067: it now
  returns whether this call removed the document; nothing else in the
  bullet changes. Add "amended by 0067 (§1 `delete`)" to the status line,
  as ADR 0046's status line does for its extensions. Do not rewrite the
  existing text.
- `docs/adr/0067-delete-reports-removal.md` — no edit; `git add` it (it is
  untracked).
- `docs/adr/README.md` — no edit; stage the index line already there.
- `.claude/skills/cumulus-conventions/SKILL.md` — line ~412 says
  `post.delete(on: db)` "is silent when the document is gone". Add that it
  returns a discardable `Bool`, `true` only when this call removed the
  document (ADR 0067). This file is the app-developer documentation.
- `docs/issues/m4/README.md` — tick the `#410` box (line 189).
- `docs/plans/issue-410.md` — this plan.

## Order of Operations

1. Change `delete(on:)` in `Model+Write.swift` (signature, return, doc
   comment, inner comment). `swift build` passes: no source target uses
   `try?` on a delete.
2. Add `_ =` to the two `try?` lines in `ReminderFormRequestTests.swift`.
   `swift build --build-tests` passes with no warning. If it reports
   another `result of 'try?' is unused` site, fix it the same way and list
   it in the PR body.
3. Extend and add the tests in `WriteIntegrationTests.swift`. With mongod
   up, `swift test --filter WriteIntegrationTests` passes.
4. Mutant check, then revert: make `delete` return `true` always; the
   second-delete, never-created and concurrent assertions must fail. State
   the result in the PR body.
5. Docs: ADR 0026 pointer and status line, SKILL.md line, tick #410 in
   `docs/issues/m4/README.md`.
6. `swift format` on the changed Swift files, then `bin/check` with mongod
   running. Put the result in the PR body.
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` is not
   required by CLAUDE.md, because no file under `Sources/cumulus` changes.
   It is still worth one run: the generated apps' `try await
   record.delete(on:)` statements compile against the changed signature,
   and that run is the only build of them. Say in the PR body whether it
   was run.
7. Stage explicit paths only (including ADR 0067, the README index line
   and this plan). Commit body names M4.

## Test Strategy

Swift Testing, real MongoDB through the suite's existing `withProbes`
helper, which skips cleanly when mongod is absent. No mocks.

In `WriteIntegrationTests`:

- `deleteRemovesExactlyOne` — wrap the delete:
  `#expect(try await gone.delete(on: db) == true)`. Keep the count and
  `kept` assertions.
- `deleteOfMissingIsSilent` — the two deletes of `never` each return
  `false`; for `once`, the first returns `true` and the second `false`.
  None throws. Update the `@Test` display name to mention the result.
- New `concurrentDeletesReportOneRemoval` — for each of about 8 probes
  (distinct slugs, because `slug` is unique): create it, then run about 16
  `delete(on: db)` calls in a `withThrowingTaskGroup(of: Bool.self)`,
  collect the results, and expect exactly one `true`. After the loop,
  `Probe.count(on: db) == 0`. Follow the task-group shape in
  `IncrementIntegrationTests.swift` (lines 60-67). `Probe` is a private
  `Equatable` struct of Sendable fields, so capturing it in `addTask`
  is fine.

Existing tests elsewhere that call `delete(on:)` as a statement are not
edited and must stay green. No golden changes: the generators' output is
byte-identical. `DriverBoundaryTests` stays green because `Bool` is the
only type added to the signature.

## Non-Goals

- Do not edit prose-swift. Its one `try?` site
  (`app/models/Subscriber+Authentication.swift:108`) is fixed by #400.
- No `Int` return, no second method (`deleteIfPresent`), no overload by
  return type, no throwing on a missing document. ADR 0067 rejects each.
- No query-wide delete (`where(…).deleteAll`), no hooks, callbacks or
  cascades on delete (ADR 0046 §5, ADR 0026 §1).
- Do not start reading `writeErrors` or add a `DeleteFailed` error.
- Do not change generator templates, `ScaffoldEmitter`, or CLI goldens to
  use the result.
- Do not build the loves controller or the `lovesCount` decrement; that is
  #400.
- Do not rewrite ADR 0026's existing delete text; add the pointer only.

## Risks

- The concurrent test depends on the server serialising deletes by `_id`.
  That is the guarantee ADR 0067 states; if the test ever sees zero or two
  `true`s, stop and report rather than loosen the assertion.
- A `try?` site outside this repo's grep (none found) would break the test
  build; step 2 catches it.
- ADR 0067 and the README index line are uncommitted in the worktree.
  They must ship in this PR.

## Complexity Assessment

low — a one-line behaviour change in one source file, two `_ =` fixes,
three test edits in one suite, and pointer-level doc updates.
