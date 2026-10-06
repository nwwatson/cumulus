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
