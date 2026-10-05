---
name: cumulus-routes-dsl-facts
description: Verified facts for planning anything on the ADR 0010 routes DSL (#112/#113/#114 and the M1 port issues) — routing-kit has no param-name precondition, Vapor exports a `Routes` type that is ambiguous in test files, generic-init diagnostic wordings pinned on 6.4 + 6.2.4, where compile-fail fixtures for CumulusCore live, and the #112/#113/#114 scope split
metadata:
  type: project
---

Verified 2026-10-05 while planning #112 (Swift 6.4 macOS, swift:6.2-noble
= 6.2.4, vapor 4.122.x, routing-kit 4.9.3 per `Package.resolved`).

- **ADR 0010 §3's reason is wrong, its decision stands.** routing-kit
  4.9.3 has *no* precondition for two parameter names at one trie position:
  `TrieRouter.Node.Wildcard.setParameterName(_:)` silently overwrites, so
  the earlier route's `req.parameters.get(name)` returns `nil`. The
  boot-time `RouteError.conflictingParameterNames` must run on the collected
  table *before* any `app.on`. Duplicate constant paths only log
  "[Routing] Overriding duplicate route". Never plan "Vapor crashes, we
  catch it" for routing conflicts.
- **Vapor exports `public final class Routes`.** An app/fixture `enum
  Routes: RouteDefinition` shadows it *inside its own module* (fine), but a
  test file that imports both Vapor and that module gets `ambiguous use of
  'Routes'` on `Routes.self`; member lookups (`Routes.notes`) happen to
  resolve. Plans must spell `CumulusFixtures.Routes` / `App.Routes` in test
  targets. (Two-module swiftc probe.)
- **Optional-generic initializer diagnostics, identical on 6.4 and 6.2.4:**
  `Resources(param:, index: C.index, show: C.edit)` with a missing `edit`
  → `type 'PostsController' has no member 'edit'` plus `generic parameter
  'P' could not be inferred` on the same line (harness checks containment,
  so pin the first). Wrong arity → `cannot convert value of type
  '… (Req, String) async throws -> some Enc' to expected argument type …`.
  **Mixing two controllers is a refusal with no pinnable wording** (6.4:
  `failed to produce diagnostic for expression`; 6.2.4: `type of
  expression is ambiguous without a type annotation`) — never promise a
  compile-fail fixture for it. The `some`→`any` result conversion on a
  curried method reference `(C) -> (Req) async throws -> some P` passed to
  `(C) -> (Req) async throws -> any P` compiles; closure bodies erasing it
  need explicit parameter types or 6.4 emits "failed to produce
  diagnostic".
- **`Get<C, P>` with `P == Void` (no placeholder) vs `P:
  LosslessStringConvertible`:** `up.path("x")` → `type '()' cannot conform
  to 'LosslessStringConvertible'`; `page.path()` → `referencing instance
  method 'path()' on 'Get' requires the types 'String' and '()' be
  equivalent`. Same wording both toolchains. An existential
  `RouteBuilder` (`buildBlock(_: any RouteContent...) -> RouteList`,
  `buildExpression(_: some RouteContent) -> any RouteContent`) satisfies
  `@RouteBuilder static var body: some RouteContent` on a protocol.
- **Compile-fail fixtures for CumulusCore live in
  `Tests/CumulusDataTests/CompileFail/`** with a `routes-` prefix: the
  harness hard-codes that directory, uses `#expect` (so it cannot move to
  the `Testing`-free `CumulusTesting`), and `.build/debug` holds
  `CumulusCore`/`Vapor` modules too. Generalising the harness is a
  follow-up, not part of a feature plan.
- **Scope split decided in the #112 plan:** #112 writes the route handler
  as a linear closure (param → constraint → parse → filters → action →
  `encodeResponse`) with no hook; #113 wraps that body in `RequestScope`.
  #114 owns the `App routes` command override and all formatting; #112 only
  exposes `app.cumulus.routeTable`. ADR 0010 gaps resolved without an
  addendum: `ParamConstraint` is `CustomStringConvertible` ("slug"/"custom"),
  `Get` segments are `:name` or literal (no `*`/`**`), a second
  `routes(_:)` call appends and the duplicate check spans the table,
  encoding is RFC 3986 unreserved-only for segments and query parts.

**Why:** each of these was a probe or checkout read that contradicted or
sharpened the ADR/issue text; re-deriving them costs a container run.

**How to apply:** cite when planning #113, #114, #124–#126, any M2
`Namespace`/`Resources(in:)` work, or any test that names the app's
`Routes` type. Related: [[cumulus-fixture-and-test-facts]],
[[cumulus-swiftc-probe-method]], [[probe-language-claims]].
