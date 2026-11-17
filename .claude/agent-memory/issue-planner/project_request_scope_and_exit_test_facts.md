---
name: cumulus-request-scope-and-exit-test-facts
description: Probed facts for planning anything that uses TaskLocal request scopes, Mutex-guarded boxes in CumulusCore, trap-message diagnostics, or Swift Testing exit tests (#expect(processExitsWith:)) — verified on Swift 6.4 macOS and swift:6.2-noble
metadata:
  type: project
---

Verified 2026-10-06 with a scratch SwiftPM package (`-warnings-as-errors`,
Swift 6 mode, `platforms: [.macOS(.v15)]`) on Swift 6.4 (Xcode 27 SDK,
Testing library 2084) and in the `swift:6.2-noble` container (Testing
6.2.4). Re-probe if the toolchain pin moves.

- **ADR 0010 §4's request-context design compiles clean:** `public final
  class RequestLocal<Value: Sendable>: Sendable` holding only `let
  file/line`, keyed by `ObjectIdentifier(self)` into one
  `@TaskLocal static var current: Box?` whose `Box: Sendable` wraps
  `Mutex<[ObjectIdentifier: any Sendable]>` (`import Synchronization`,
  available on both platforms). Getter `as! Value` is fine with a comment.
  On a class the setter is plain `set` — `nonmutating set` is a hard
  error ("not valid on setters in classes").
- **Sync + async `run` overloads over `TaskLocal.withValue` are an
  overload-pick trap:** a body with no `await` resolves to the sync
  overload, and `await` on it is an *error* under warnings-as-errors
  ("no 'async' operations occur within 'await' expression"); same for a
  spurious `try` ("no calls to throwing functions"). Plans must say which
  overload each call site gets.
- **Swift Testing exit tests work on both toolchains:** `await
  #expect(processExitsWith: .failure, observing:
  [\.standardErrorContent]) { … }` returns an `ExitTest.Result?` whose
  `standardErrorContent` (bytes) carries the `fatalError`/
  `preconditionFailure` text, so a trap *message* can be asserted
  verbatim. The closure runs in a child process (no `withApp`, no Mongo,
  no non-Sendable captures). First-use in the repo was planned for #113;
  still run them in the container when a plan relies on them.
- **Exit tests on a `preconditionFailure` need a `#if DEBUG` stderr gate
  (probed 2026-11-13, scratch package, 6.4.2 macOS + 6.2.4 noble):**
  SwiftPM defines `DEBUG` under `swift test` and not under `-c release` on
  both; `processExitsWith: .failure` passes in both configurations, the
  message is in stderr only in debug (release: 0 bytes macOS, 56-byte
  banner Linux). Shape: keep the exit half unconditional, wrap the
  `standardErrorContent` assertion in `#if DEBUG`, and `_ = result` in
  `#else` (warnings are errors). `@testable import` compiled under
  `swift test -c release` in the scratch package without
  `-enable-testing`; the repo's own release test build is unprobed.
- Exit-test closures may name file-scope `private` types and write KeyPath
  literals inline; `\(M.self)` for a private file-scope struct prints the
  bare name (no discriminator). The repo's exit tests use no `#if os` guard
  and no trait.
- A test file importing only `Testing` + `@testable CumulusData` can write
  `Predicate<M>` unqualified (the #139 ambiguity needs Foundation/Vapor).
- "No death tests" comments are a recurring stale claim in
  CumulusDataTests and old plans; grep `death test` over `Tests Sources`
  rather than trusting an issue's list of files (#180 named two of three).
- **50-task TaskLocal isolation** inside `withTaskGroup` is sub-millisecond
  — no need for `.running` servers to prove per-request isolation; the
  in-memory `TestingApplicationTester` is `Sendable` and runs the handler
  on the calling task.

**Why:** these decide whether a trap-based diagnostic is testable (it is,
exactly) and keep the next request-scoped feature (M2 identity/flash,
mailers rendering a layout) from re-probing the storage shape.

**How to apply:** cite for #113 follow-ups, M2 `req.identity`/flash, any
"fatalError with a message" criterion, and any plan adding
`Synchronization` to a framework target. Related:
[[cumulus-fixture-and-test-facts]], [[cumulus-probe-language-claims]].
