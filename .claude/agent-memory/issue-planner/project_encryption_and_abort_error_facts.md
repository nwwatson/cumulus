---
name: cumulus-encryption-and-abort-error-facts
description: Probed facts for planning anything on EncryptedString / ADR 0073, AbortError-conforming error types, or new callers of Condition.path — the stored-vs-default `reason` trick, redaction conformances, KeyPath valueType, and who really goes through Condition.path
metadata:
  type: project
---

Probed 2026-12-16 with Swift 6.4.4 on macOS while planning #442 (ADR 0073). **Not probed on
6.2 / Linux.**

- **An `AbortError` struct may have a stored `reason` of another type.** `public let reason:
  Reason` (an enum) coexists with Vapor's protocol-extension default `var reason: String {
  status.reasonPhrase }`; through `any AbortError` the value is `"Internal Server Error"`. Adding
  an explicit `var reason: String` is `invalid redeclaration of 'reason'`. Consequence: Vapor's
  `ErrorMiddleware` puts `abort.reason` in the JSON body **and** in its log line
  (`Logger+Report.swift:28-31`), so such an error hides its detail from the client and from the
  request log alike; the detail lives only in `description`. Cumulus `errorPages` delegates to
  the same Vapor middleware, so the same holds.
- **Redaction recipe that works:** `CustomDebugStringConvertible` + `CustomReflectable` with no
  children, and *not* `CustomStringConvertible`. `print`, interpolation, `String(describing:)`,
  `String(reflecting:)`, `debugPrint` and `dump` of the value and of a struct holding it (also
  as an optional) all show the debug text. `JSONEncoder` still writes whatever `encode(to:)`
  writes.
- **A non-`CustomStringConvertible` type in a template:** `buffer.text(x)` / `buffer.escaped(x)`
  give `instance method 'text' requires that 'X' conform to 'CustomStringConvertible'`; the
  optional form `buffer.text(x?)` gives `no exact matches in call to instance method 'text'`.
  Mark the non-optional line in a compile-fail fixture. CumulusView typechecks standalone with
  `swiftc -package-name cumulus -typecheck $(find Sources/CumulusView -name '*.swift') probe.swift`.
- **`type(of: keyPath).valueType`** on a `PartialKeyPath<M>` compares correctly against `T.self`
  and `T?.self`.
- **`Condition.path(_:)` has more callers than ADRs list.** Besides conditions, `FieldUpdate`,
  `sort` and `unique`: `Index.init` and `Index.text`, the private `ValidationRule` init behind
  `presence`/`length`/`format`, and `ValidationErrors.add(_:_:)` and its subscript.
  `readonlyFields` uses `fieldPath` directly. Any check added to `path(_:)` reaches all of them,
  so its message must be true for all of them. A type that is refused there must resolve its
  own path with `M.fieldPath`, never `Condition.path`.
- **`SecretsError` texts are shared.** `.missing` says "to sign cookies" and `.notConfigured`
  names `configure()` and `SECRET_KEY_BASE`; a second variable needs a per-variable clause.
  Only `SecretsError.swift` contains "to sign cookies"; `SecretsTests` pins the variable name,
  "at least 32 bytes" and "openssl rand -hex 64".
- **Target graph:** `CumulusDataTests` has no direct `CumulusQueue` dependency and does not
  `@testable import CumulusCore`; a job-context test belongs in `CumulusQueueTests`, and a test
  seam CumulusDataTests must call in CumulusCore has to be `package`.
- **Worktrees start without `.build`** (no `debug`, no `checkouts`); read Vapor sources from
  the main checkout's `.build/checkouts`, and tell the implementer to `swift build` first.
- **ADR "decision N" sentences can contradict the Consequences section** (0073: decision 5
  says `presence` works on an encrypted field, decision 6 traps it). Plan against the
  Consequences, pin the behaviour with a test, and list the tension as an open question.
