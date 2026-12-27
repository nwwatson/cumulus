# 0111 — A query on a field that cannot be queried throws when it runs, and never stops the server

**Status:** accepted · 2026-12-27 · amends 0013 §2, 0021 and 0073 decision 6
(queries only: a model's own declarations still trap)

Issue #694, milestone M6. Found while writing the Models basics guide, which
had to warn readers that a query can stop their server.

## Pulling need

Each of these compiles:

```swift
Post.sort(\.readingMinutes)                    // a computed property
Post.where(\.preview?.description == "hello")  // through an optional @Embedded value
```

ADR 0013 §2 made the unresolvable KeyPath a `preconditionFailure`, and ADR 0021
accepted that on the grounds that the mistake is expected to show up in
development. When it does not, because the page is rarely opened or has no
test, one visit ends the process and every other request in it. A release
build prints nothing, so the log does not say why.

Cumulus has since settled the same question the other way where a mistake
belongs to one request: `DeleteAllRefused` is thrown "so it fails that
request, not the server" (ADR 0100 §2).

## What an app developer writes

Nothing changes. No `try` is added where a query is built, so scopes stay
plain values:

```swift
static var quickest: Query<Post> { Post.sort(\.readingMinutes) }   // builds

let posts = try await Post.quickest.all(on: req.db)                // throws
```

The request answers 500, the server carries on, and the log says:

```
Post has no stored field for \Post.readingMinutes. A computed property, a path
into an array element and a path through an optional value cannot be queried.
```

**Rails analogue:** `ActiveRecord::StatementInvalid` ("no such column:
reading_minutes"). It is also raised when the relation runs, not when it is
built. **Divergence:** a misspelt field does not compile here, and the error is
found before anything is sent.

## Decisions

1. **`UnqueryableField<M>` is a typed error.** It carries the KeyPath as text
   and a `reason`: `.notStored` or `.encrypted`. It is not an `AbortError`, so
   Vapor answers 500 and does not show the message to visitors outside
   development.
2. **A `Condition`, a sort and a `FieldUpdate` remember what is wrong with
   them.** The query keeps the first problem, through `.or` and through later
   calls.
3. **Every terminal throws it first,** before the answer to a blank text
   search, so the mistake shows on the first run whatever was searched for.
   This covers reads, counts, `pluck`, `batches` and `each` (at the first
   iteration), `firstOrInsert`, `updateAll` and `deleteAll`.
4. **A bad condition is never dropped.** Dropping it would widen the query,
   and `deleteAll` would delete too much. Its filter fragment is
   `{$expr: false}`, which matches nothing, so a future terminal that forgot
   the check would touch no document. `FieldUpdate.updateDocument` throws
   rather than leaving a change out.
5. **An `EncryptedString` in a query throws too.** It goes through the same
   check and had the same effect on the server.
6. **What a model declares still traps.** `indexes`, `validations`,
   `readonlyFields`, `attach`, `ValidationErrors.add` and `EncryptedString`'s
   own KeyPaths are unchanged. So are the checks that are not about fields:
   `skip` or `limit` with `updateAll`, `deleteAll` or `batches`, a change to
   `_id`, overlapping changes, and `text` without a text index.

## Limit

The message prints the KeyPath as Swift does. Swift can name a computed
property only when it finds the program's symbols. Otherwise it prints
`\Post.<computed 0x… (Int)>`, with the property's type. The model is always
named.

## Rejected

- **`where` and `sort` that throw.** Every scope and every chained call would
  need `try`, to report a mistake that the terminal can report just as well.
- **Taking `WritableKeyPath` instead of `KeyPath`.** A read-only computed
  property and a path through an optional would no longer compile, which is
  attractive. But a `let` field and, outside its file, a `private(set)` field
  are read-only KeyPaths too, so valid queries would stop compiling, and a
  computed property with a setter would still get through. It would also
  change the signature of every condition.
- **Making paths through an optional embedded value work.** That is a feature,
  not this fix, and no port or guide needs it (ADR 0021).
- **Logging the problem and returning no results.** The page would look right
  and be wrong.
