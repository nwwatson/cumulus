# 0062 — `readonlyFields` is checked by `@Model` at compile time and resolved at boot

**Status:** accepted · 2026-12-12 · amends 0061 decision 1 and "What it touches"
· amended by 0094 (a path into an embedded value is accepted; every `Attachment?` must be listed)
· amended by 0112 (decision 3: `save` of a model that is not registered throws)

Issue #376. Found in the post-merge review of #374 (ADR 0061).

## Pulling need (M3)

ADR 0061 gave `Model` a requirement with a default:

```swift
static var readonlyFields: [PartialKeyPath<Self>] { get }   // default: []
```

Prose-swift's `Post` (`subscribersNotifiedAt`) and `Newsletter` (`status`,
`scheduledFor`, `sentAt`, `recipientsCount`) use it so that a stale admin
`save` can't undo a send claim. If it is undone, every subscriber gets a
second copy of a mass mail. M3's #314 demo sends real mail. The review
found two ways the protection is lost without anyone noticing:

1. **A natural declaration misses the requirement.** Each of these compiles
   cleanly, warnings as errors included, and the `[]` default wins:

   ```swift
   static let readonlyFields = [\Post.subscribersNotifiedAt]          // [WritableKeyPath<Post, Date?>]
   static var readonlyFields: [KeyPath<Post, Date?>] { [\.subscribersNotifiedAt] }
   var readonlyFields: [PartialKeyPath<Post>] { [\.subscribersNotifiedAt] }  // not static
   extension Post { static let readonlyFields = [\Post.subscribersNotifiedAt] }
   ```

   A scratch test showed `readonlyFieldNames == []`, and a stale `save`
   wrote the claimed field back to `nil`. `indexes` and `validations`
   don't have this hole, because their element types (`Index<Self>`,
   `ValidationRule<Self>`) are what inference produces anyway.
   `PartialKeyPath` is never what inference produces for a single-type list.
2. **A bad KeyPath traps at the first `save`, not at boot.**
   `[\.typography.headingFont]` on a rarely saved model boots fine. The
   first save in production then stops the process.

## The app developer's code

Nothing changes for a correct declaration. Prose's models stay exactly as
they are:

```swift
@Model("posts")
struct Post {
    var id: ObjectID
    var subscribersNotifiedAt: Date?
    // …

    static var readonlyFields: [PartialKeyPath<Post>] { [\.subscribersNotifiedAt] }
}
```

Each silent miss is now a compile error on the developer's own line:

```swift
@Model("posts")
struct Post {
    var id: ObjectID
    var subscribersNotifiedAt: Date?

    static let readonlyFields = [\Post.subscribersNotifiedAt]
    // error: 'readonlyFields' must be declared as 'static var readonlyFields: [PartialKeyPath<Post>]';
    //        '@Model' cannot check any other spelling against the 'Model' requirement
}

extension Post {
    static let readonlyFields = [\Post.subscribersNotifiedAt]
    // error: invalid redeclaration of 'readonlyFields'
}
```

A KeyPath that `save` can't leave alone stops the app at boot, in
`configure(_:)`, when the model is registered:

```swift
app.cumulus.models = [Post.self, Newsletter.self]
// Fatal error: Newsletter.readonlyFields: \Newsletter.typography.headingFont is
// typography.headingFont, which is not a top-level stored field save can leave
// alone (ADR 0061 §1, ADR 0062)
```

## Rails analogue

`attr_readonly :subscribers_notified_at`. Rails can't check the names at
all: `attr_readonly :subscribers_notifed_at` (misspelt) is accepted, and
the column is silently written. Cumulus already turned a misspelling into a
compile error by using KeyPaths (ADR 0061). This ADR closes the two gaps
that remained: the requirement's *type*, and paths the compiler accepts but
`save` can't honour.

Where Swift makes the design deliberately different: there's no runtime
hook to inspect a class body when it loads. The compile-time stand-in is
the macro, which already reads every member of a `@Model` struct (ADR
0013), and Swift's own redeclaration rule. Without runtime model discovery,
"boot" means the one place an app lists its models: `app.cumulus.models`
(ADR 0013 §8).

## Decisions

### 1. `@Model` always settles `readonlyFields`, and `Model` loses the default

- When the struct body declares nothing named `readonlyFields`, `@Model`
  emits `static var readonlyFields: [PartialKeyPath<T>] { [] }` in the
  extension it already generates.
- The protocol extension's `[]` default is removed. A model now gets
  `readonlyFields` either from its own body or from the macro, never from
  an inference miss.
- **Extensions:** `@Model` also emits an unavailable instance twin,
  `@available(*, unavailable, message: …) var readonlyFields: Never`. It is
  emitted whether the default is emitted or the body declared the static
  member. A declaration in an extension, static or instance and of any
  type, now collides with one of the two as `invalid redeclaration of
  'readonlyFields'`. Without the twin, an instance member in an extension
  would compile beside the static one and be silently ignored (found in
  the review of #377).
  So `readonlyFields` has to live in the struct body, next to the stored
  fields it names. This restriction is the price of making the miss
  impossible: the macro can't see extensions, and anything it can't see
  could otherwise reintroduce the silent default. The redeclaration rule
  holds within the model's own module, on Swift 6.2 and 6.4 alike. An
  extension in *another* module still compiles and is silently unused.
  An app is one module, so this is a recorded limit rather than a hole
  the M3 apps can fall into.
- **Protocol-extension defaults are not witnesses any more.** On master,
  a `static var readonlyFields` in an extension of a refined protocol
  (`extension Notifiable`), or in `extension Model where Self == Post`,
  became the witness. Now the macro's concrete member shadows it, and it
  is silently unused. The macro can't see either, so this is a second
  recorded limit: `readonlyFields` counts only when it is declared in the
  struct body. Nothing in Cumulus or prose-swift uses that shape.
- `@Model`'s attached-macro `names:` list (`Sources/CumulusData/Macros.swift`)
  gains `named(readonlyFields)`.
- **Hand-written conformers:** no source target or generator template has
  one, because `fieldPath` makes the macro the only practical author. A
  few test fixtures do, and they gain the member. A hand-written `Model`
  now fails to conform without the requirement instead of silently
  getting `[]`.

### 2. A `readonlyFields` in the struct body must be spelled with the requirement's type

`@Model` reports an error on any member named `readonlyFields` that isn't
a `static var` or `static let` whose type annotation is
`[PartialKeyPath<Self>]` or `[PartialKeyPath<T>]`, where `T` is the struct
itself. `Array<…>` and a `Swift.` prefix are accepted spellings.

These are all errors:

- no annotation;
- `[KeyPath<…>]`, `[WritableKeyPath<…>]` or any other element type;
- an instance member;
- a `func`.

As with every other `@Model` diagnostic, the macro then emits no extension.
The check is syntactic, so it stays exact: it accepts only spellings that
are certain to satisfy the requirement. A type alias for the array is
refused, and the error says how to spell the type instead. The message
names `static var`. A `static let` stored KeyPath array passes the macro,
but Swift 6 refuses it on concurrency grounds (`PartialKeyPath` isn't
`Sendable`), so the message doesn't recommend it.

### 3. Each registered model's readonly KeyPaths are resolved at boot

- Resolution no longer happens only inside `save`. It is a non-trapping
  check, `Model.readonlyFieldsProblem: String?`, which returns `nil` or a
  message naming the model, `readonlyFields`, the KeyPath and the reason:
  - a path into an embedded value;
  - `id`;
  - a computed property, or a path the macro's `fieldPath` doesn't
    resolve. This used to trap with `Condition`'s query message, which
    never mentioned `readonlyFields`.
- **Boot:** setting `app.cumulus.models` runs the check for every model
  and traps on the first problem. The setter is the one point every app
  passes through in `configure(_:)`, so `serve`, `db prepare`, `db seed`
  and tests all fail there before any request or save. A debug build
  prints the message first. A release build stops without it (ADR 0021),
  the same as the `save` trap it replaces. `registerFrameworkModel` runs
  the same check.
- **`db prepare`:** `IndexPreparer.prepare` runs the check again over the
  models it's given, before touching the server. It throws
  `InvalidReadonlyFields`, a typed error that carries the message, so a
  caller that passes models directly (tests, a future CLI path) gets the
  error rather than a trap.
- **`save`** still resolves through the trapping path. A model that isn't
  registered in `app.cumulus.models` therefore keeps ADR 0061's
  first-save trap, now with the same message. `app.cumulus.models` already
  documents that a model left out of it "keeps working but gets no
  indexes"; it now also gets no boot check.

### 4. Two notes on ADR 0061 §2's pipeline

- **Field order.** `$mergeObjects` writes the readonly fields after the
  model's other fields, so a saved document's key order differs from a
  `replaceOne` write. Nothing in Cumulus or MongoDB depends on top-level
  key order. `Codable` decoding is by key.
- **An unchanged save.** The pipeline update reports matched 1, modified 0
  for a save that changes nothing. ADR 0026 §2's "not found is zero
  matched" rule applies, so it succeeds, and a test now pins this on the
  pipeline path as well as the `replaceOne` path.

## What it touches

- **CumulusDataMacros:**
  - `ModelMacro` checks a body member named `readonlyFields`, or emits the
    default;
  - one new `MacroDiagnostic`;
  - macro expansion tests for each refused form, the accepted spellings,
    and the emitted default. The expected expansions of existing models
    gain the emitted member.
- **CumulusData:**
  - the `Model` requirement loses its default;
  - `readonlyFieldsProblem`, and `readonlyFieldNames` traps through it;
  - the `models` setter and `registerFrameworkModel` check it;
  - `IndexPreparer.prepare` throws `InvalidReadonlyFields`;
  - integration tests for boot-time and prepare-time failure, the computed
    property message, and the unchanged pipeline save.
- No new dependency and no migration. prose-swift needs no change, because
  both of its declarations are in the struct body with the required type.

## Rejected

- **Diagnose the body only, keep the `[]` default.** This closes the
  in-body forms but leaves `extension Post { static let readonlyFields = … }`
  silent, and an extension is exactly where a later "concern"-style file
  (`Post+Notifiable.swift`) would put it.
- **Reshape the requirement as a result builder or a function.** Any
  requirement that has a default has a near-miss signature that silently
  picks the default. Reshaping it moves the hole rather than closing it.
- **A macro-generated test or a runtime `Mirror` probe that looks for a
  stray `readonlyFields`.** Neither can see a static member that doesn't
  satisfy the requirement. It's more magic than it's worth.
- **Resolve at boot by walking every `Model` type in the binary.** Swift
  has no runtime type enumeration (ADR 0013 §8). The registered list is
  the only list.
- **Throw from `configure` instead of trapping in the setter.** The setter
  can't throw. A separate `try app.cumulus.checkModels()` call is one more
  line every app has to remember, which recreates the "silently skipped"
  failure this ADR exists to remove.
