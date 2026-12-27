# 0030 — `ValidationRule`: the rule type's name, and the validation details ADR 0026 left open

**Status:** accepted · 2026-12-03 · extends 0026 decisions 2, 3, 4 and 6
(replaces the type name in decision 4 and "empty" in its rule table; the
rest of 0026 stands)
· amended by 0112 (a rule on a field that is not stored makes the write throw)

Issue #204, M2. The admin post form needs field errors for its 422
re-render (#218), and the generated User needs them for setup (#212).
Planning #204 found that ADR 0026's type name does not compile beside
Vapor, and that several details of the rules were not settled.

## The canonical example

Prose's `post.rb` and `concerns/sluggable.rb`, ported:

```swift
enum Slug {
    // Computed, not `static let`: `Regex` is not `Sendable` (decision 2).
    static var format: Regex<Substring> { /[a-z0-9]+(?:-[a-z0-9]+)*/ }
}

@Model("posts")
struct Post {
    var id: ObjectID
    var title: String
    var slug: String
    var metaDescription: String?
    // …

    static var validations: [ValidationRule<Post>] {
        [
            .presence(\.title),
            .length(\.metaDescription, max: 160),
            .presence(\.slug),
            .format(\.slug, Slug.format, message: "must be URL-safe (lowercase letters, numbers, hyphens)"),
            .unique(\.slug),
        ]
    }
}

// A rule of the app's own:
.custom { user, errors, write in
    if user.email.hasSuffix("@example.com") { errors.add(\.email, "must be a real address") }
}
```

## Decisions

### 1. The rule type is `ValidationRule<M>`

Vapor declares a public top-level `struct Validation`. Probed 2026-12-03
on Swift 6.4.2: in a file that imports Vapor and CumulusData,
`[Validation<Post>]` fails with "cannot specialize non-generic type
'Validation'". Vapor's type wins, and the message never mentions Cumulus.
ADR 0023 decision 4 forbids the reuse and `PublicTypeNameTests` enforces
it. `ValidationRule`, `ValidationErrors` and `ValidationFailed` are free.

### 2. `.format` takes its regex as an autoclosure

`Regex` is not `Sendable` on Swift 6.4.2 or 6.2.4, so a rule cannot
capture one. The parameter is
`@autoclosure @escaping @Sendable () -> Regex<Output>`, and the rule
builds the regex at each check. The call site is ADR 0026's. An app
declares a shared pattern as a computed static. Capturing a local regex
variable is a compile error.

### 3. Blank means nil, empty or only whitespace

`.presence` fails on it; `.length` and `.format` pass on it. ADR 0026
said "empty" for the last two. Rails' `allow_blank` includes whitespace
(checked on ActiveModel 8.1.4.1), and one definition covers all three.

### 4. `.unique` skips the pre-check for a nil optional

The unique index then decides: a sparse index admits many nils, and a
non-sparse index refuses the second, which maps to the same field error.
Querying for nil would refuse values a sparse index allows.

### 5. `.custom` receives the model, the errors and the write context

Its type is `@Sendable (M, inout ValidationErrors<M>, WriteContext) async
throws -> Void`. An error it throws propagates unchanged.

### 6. Errors are added with `add(_:_:)` and `add(base:)`

The first takes a KeyPath and a message. A KeyPath that is not a stored
field traps on adding and on reading, as in every path-taking API (ADR
0013 §2). Errors on non-stored input such as `password` are left to #212.

### 7. Length counts Swift `Character`s

A family emoji counts as 1 here and 7 in Ruby, which counts code points.
A reader sees one character.

### 8. The duplicate-key mapping does not need a `.unique` rule

ADR 0026 decision 6 keys the mapping on `M.indexes`, and that stands: any
declared single-field unique index maps. If a `.unique` rule exists for
the field, its `message` is used, so the pre-check and the backstop read
the same. The server's message contains the duplicated value, which is
user input, so matching is anchored to the namespace and the whole index
name. It is never a substring search.

## Rails analogue and the divergence

`validates` with `presence`, `length`, `format` and `uniqueness`, custom
validators and `errors.add`. KeyPaths make a misspelt field a compile
error. The other differences are the computed regex (decision 2),
nil under uniqueness (decision 4), length counting (decision 7), and the
`.custom` rule's explicit errors argument in place of `record.errors`.

## Rejected

- **Keep `Validation` and write `CumulusData.Validation<Post>` beside
  Vapor.** The failure names the wrong type, and it needs an exemption
  from ADR 0023.
- **A `String` pattern for `.format`.** It loses Swift's compile-time
  regex check and is stringly typed.
- **An `@unchecked Sendable` box around the regex.** Nothing proves it
  safe.
- **Rails' rule that nil collides with nil.** It contradicts a sparse
  unique index.

## Consequences

- #204 adds `ValidationRule.swift`, not `Validation.swift` as ADR 0026
  lists, plus `ValidationErrors.swift` and `ValidationFailed.swift`, all
  in CumulusData.
- `Sources/CumulusCore` and CumulusDataMacros are not touched.
- Two #203 tests change: a duplicate slug on a declared unique index now
  throws `ValidationFailed` (ADR 0026 decision 6).
- No new dependencies, no migrations.
