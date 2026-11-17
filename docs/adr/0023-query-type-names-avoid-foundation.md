# 0023 — `Condition<M>` and `SortDirection`: query type names that do not collide with Foundation

**Status:** accepted · 2026-11-17 · amends 0013 §3 (does not supersede it)

ADR 0013 named the query builder's condition type `Predicate<M>`, and #104's
implementation named the direction enum `SortOrder`. Foundation declares
top-level types with both names (`Predicate` backs `#Predicate`; `SortOrder`
is `.forward`/`.reverse`), and Swift puts every imported module's types in
one flat lookup scope. So any file that imports `CumulusData` and Foundation
fails as soon as it *writes* either name: `'Predicate' is ambiguous for type
lookup in this context`. Vapor re-exports Foundation (`@_exported import
Foundation`), but Vapor isn't needed to trigger this: every Prose model
declaration file already writes `import Foundation` for `Date`
(`prose-swift/app/models/Category.swift`, `Page.swift`, …). The
diagnostic doesn't mention Cumulus. Issue #139; found in the #138 review.

Code that never writes the names is unaffected. A leading-dot factory or
`.descending` is looked up as a member of the parameter's type, which the
compiler already knows, so `Post.where(.in(\.status, [...])).sort(\.title,
.descending)` typechecks today.

**The Prose need (M1).** `Post+Discoverable.swift`'s `previous(to:)` and
`next(after:)` are the same query with the comparison and the direction
flipped. Factoring them into one helper means writing both type names in a
signature:

```swift
import CumulusData
import Foundation

extension Post {
    /// Rails: `previous_post` (discoverable.rb:11).
    static func previous(to post: Post, on db: Database) async throws -> Post? {
        guard let at = post.publishedAt else { return nil }
        return try await neighbour(\.publishedAt < at, .descending, on: db)
    }

    /// Rails: `next_post` (discoverable.rb:15).
    static func next(after post: Post, on db: Database) async throws -> Post? {
        guard let at = post.publishedAt else { return nil }
        return try await neighbour(\.publishedAt > at, .ascending, on: db)
    }

    private static func neighbour(
        _ condition: Condition<Post>, _ direction: SortDirection, on db: Database
    ) async throws -> Post? {
        try await Post.live.where(condition).sort(\.publishedAt, direction).first(on: db)
    }
}
```

## Decision

1. **`Predicate<M>` is renamed `Condition<M>`.** It has the same shape,
   operators, static factories (`.in`, `.notIn`, `.contains`,
   `.containsAny`, `.exists`, `.or`) and `description`.
   `where(_ conditions: Condition<Self>...)` takes it, and the internal
   `Condition<M>.path(_:)` helper keeps its role.
2. **`SortOrder` is renamed `SortDirection`**, with the same cases
   `.ascending` / `.descending`. The `sort(_:_:)` parameter label stays
   unlabelled; its internal name becomes `direction`.
3. **No deprecated typealiases.** There are no external users yet; Prose is
   the only app, and it writes neither name. A
   `@available(*, deprecated, renamed:)` alias named `Predicate` would bring
   back the ambiguity it is meant to ease.
4. **Naming rule for every public CumulusData/CumulusCore/CumulusView type
   from now on:** a public top-level type must not reuse the name of a
   top-level type in Foundation or Vapor, since app files import them next
   to Cumulus. #190 audits existing names against this rule.
5. **A compile fixture pins it.** The `CompileFailTests` harness (#104)
   typechecks a fixture that imports `CumulusData`, Foundation and Vapor and
   writes `Condition<M>` and `SortDirection` in signatures; it must
   typecheck. The harness today only asserts failure, with a "marked line
   removed must typecheck" control. Whether the fixture reuses that control
   or the harness gains a plain "must compile" assertion is a plan detail.

### Rails analogue

The Active Record Query guide calls `where` arguments **conditions** ("Hash
Conditions", "Array Conditions", "NOT Conditions"), and `order` rejects a bad
value with `Direction "…" is invalid`. Both new names are the Rails words.
Rails doesn't have this problem because Ruby constants live in nested
namespaces and Active Record doesn't share one with the standard library.
Swift's flat lookup across imported modules means a framework that is always
imported next to Foundation has to avoid Foundation's names. No compile-time
mechanism (macro, result builder) helps with that; only choosing different
names does.

### Spellings in earlier ADRs

ADR 0013 stays as written (accepted ADRs are not edited; docs/adr/README.md).
Read its §3 with these substitutions. The same substitutions apply
where ADR 0015 (line 21), ADR 0016 (line 114) and
`0021-optional-embedded-is-enforced-at-runtime.md` (line 13) write
`Predicate` / `Predicate<M>.path(_:)`:

| ADR 0013 | This record |
|---|---|
| `Predicate<M>` (§3 "Static factories on `Predicate<M>`") | `Condition<M>` |
| "predicates" passed to `where(_:...)` | conditions |
| `SortOrder` (the direction `sort(_:_:)` takes; #104, not ADR 0013) | `SortDirection` |

## Rejected

- **Keep the names and document `CumulusData.Predicate`** (#139 option 2).
  Every app hits a diagnostic that doesn't mention Cumulus before it finds
  the workaround, and the workaround puts the module name in app code.
- **Have `cumulus new` generate `typealias Predicate =
  CumulusData.Predicate`** (a declaration in the app's own module shadows
  imported ones). More magic than it's worth: it silently hides Foundation's
  `#Predicate`, and it doesn't help the framework's own tests or packages.
- **Rename only `SortOrder`** (#139 option 3). It leaves the more common
  clash: the first helper that takes a condition as a parameter still breaks.
- **`Filter<M>`.** Cumulus already uses "filters" for controller
  before-actions (`prose-swift/app/filters/`), so the word would mean two
  things.
- **`QueryPredicate<M>`.** It avoids the clash, but it is longer and has no
  Rails counterpart.

## Verification

`Condition` and `SortDirection` were probed with `swiftc -typecheck` against
Foundation (Swift 6.4.2): neither is declared there, while `Predicate` and
`SortOrder` are. Neither name is a top-level type in any `.build/checkouts`
source, Vapor and NIO included. swift-syntax has nested
`…Syntax.Condition` enums, but those are member types, and only the macro
target imports swift-syntax. The cached Vapor module couldn't be loaded
(built by Swift 6.3.3), so Decision 5's fixture is the check against Vapor
itself.

## Consequences

- It is a source-breaking rename inside CumulusData. Prose names neither
  type, so it needs no port change.
- The four `CumulusData.Predicate<Article>` workarounds in
  `Tests/CumulusDataTests/QueryTests.swift` are removed.
- #121 (the Prose `live` scopes) and #190 (the public-type-name audit)
  inherit the naming rule in Decision 4; #190 also takes the
  `FieldPath`/MongoKitten clash observation.
