# Issue #205: ODM: lifecycle callbacks (BeforeValidation, BeforeSave, BeforeCreate, AfterCreate)

## Understanding

`create(on:)` and `save(on:)` (#203) validate (#204), stamp and write. They
run no hooks. #205 adds the three hooks of ADR 0026 decision 5 to that same
path, so a model can compute fields on write: Prose's slug, plain text and
reading time, session token and expiry, and the User's identity.

**ADR 0026 amends the issue**, and the issue's own banner says so:

- The hooks are three protocol methods on `Model` with no-op defaults:
  `beforeValidation`, `beforeSave`, `beforeCreate`. There is no
  `Callbacks<M>` builder and no closure list.
- There are no after-callbacks. `AfterCreate` in the title is M3's.

**What exists today (origin/master fc1cb5e), checked:**

| Piece | State |
|---|---|
| `WriteContext` (`db`, `operation`, `now`) | exists, public, built once per `create`/`save` |
| `create(on:)`, `save(on:)`, `delete(on:)` | exist; `create`/`save` run validations, stamp a copy, write |
| `ValidationRule`, `ValidationErrors`, `ValidationFailed`, the 11000 mapping | exist |
| `beforeValidation`, `beforeSave`, `beforeCreate` | **do not exist anywhere** — not on `Model`, not stubbed, not called |
| `String.parameterized`, `String.ifEmpty(then:)` | exist in `Sources/CumulusCore/Inflections.swift` (CumulusData imports CumulusCore) |
| A `Slug` type | exists only as app/test code: ADR 0030's example and a private enum in `ValidationRuleTests.swift` |

So what is new is small: three `Model` requirements with defaults, three
calls in `Model+Write.swift`, their documentation, and the tests.

**Prose behavior planned against** (read from
`~/Projects/full-stack-vapor/prose-rails/app/models`):

- `concerns/sluggable.rb`: `before_validation :generate_slug, if: -> {
  slug.blank? && send(attribute).present? }`. Blank includes
  whitespace-only. `generate_slug` sets `title.parameterize`, then while
  `where.not(id: id).exists?(slug: slug)` tries `base-1`, `base-2`, …
  The model's own row is excluded. It runs on create **and** update, so
  blanking a slug on an edit regenerates it. A title that parameterizes to
  `""` leaves the slug blank and presence fails.
- `post/searchable.rb` then `post.rb`: `before_save` sets `body_plain`,
  then `reading_time_minutes = [(words / 238.0).ceil, 1].max`. Two
  `before_save`s; ADR 0026 decision 5 has the model call them in order
  from one `beforeSave`.
- `session.rb`: `before_create` sets the token and `expires_at ||=
  14.days.from_now`.
- `concerns/identity_backed.rb`: `before_validation … on: :create` builds
  another record. In Cumulus that is `beforeValidation` branching on
  `write.operation == .create`.

### Interpretations this plan is written against

1. **Hooks mutate the caller's value in place, and their changes stay
   whatever happens next.** ADR 0026 decision 2: "The model value is
   untouched apart from what its hooks changed (for example a generated
   slug)". So after a `ValidationFailed`, a thrown hook error or a refused
   write, `self` keeps what the hooks set, and is still **unstamped**
   (stamping stays on a copy, as #203 built it). The ADR states this for
   validation failure; this plan applies the same rule to the other
   failures because it is the simplest behavior consistent with it. #203's
   doc comment "when this throws, `self` is unchanged" becomes untrue for
   models with hooks and is reworded. A hook that throws halfway leaves
   its partial mutation on the value.
2. **`Slug.unique(from:for:on:)` is app code, not framework API.** See ADR
   Coverage. The acceptance test declares it as test code.

## Milestone

M2 (Admin CRUD, PRD §5). The Prose needs: the admin post form creates a
post from a title alone and stores a derived slug (#218's first acceptance
criterion), `bodyPlain` and `readingTimeMinutes` are recomputed on save
(#218 decision 5), and the generated `Session` sets its token and expiry
in `beforeCreate` (#212).

## ADR Coverage

**Covered. No new app-facing API beyond what is accepted.**

- The three hooks, their signatures, their no-op defaults, `WriteContext`,
  the write order and "a throwing hook aborts and propagates unchanged":
  **ADR 0026** decisions 1 and 5 (accepted 2026-12-01).
- What the value holds after a failure: ADR 0026 decision 2
  (interpretation 1 above extends its wording from validation failure to
  every failure; if the reviewer reads that as new behavior, it is a
  one-line amendment record, not a redesign).

**`Slug` — no gap, because nothing is added.** ADR 0026's canonical
example marks `Slug.unique(from: title, for: self, on: write.db)` with
`// app code`. It also writes `Slug.format` unmarked, but ADR 0030's
canonical example declares that very `enum Slug { static var format … }`
inside the app, and `ValidationRule.swift`'s doc comment shows it the same
way. No accepted ADR gives CumulusData a `Slug` type, a uniquifying
helper, or a `slugged_from`-style declaration. Therefore:

- #205 ships **no** `Slug` in `Sources/`. The slug rule is written as
  test code in the acceptance test, using only public API
  (`String.parameterized`, `Model.where`, `==`, `!=`, `exists(on:)`).
- #218 writes the real one in prose-swift.
- If a later issue wants a framework helper (for example so `cumulus g
  scaffold` can emit slug code, #213), that is new app-facing API and
  **needs `/design-api`** first. It is not this issue's.

## Files to Touch

- `Sources/CumulusData/Model.swift` — add the three hook requirements to
  `protocol Model` (they must be requirements, not extension-only methods,
  or `create`/`save` in the protocol extension would statically call the
  defaults) and their no-op defaults in the extension. Document each with
  `///`, its Rails analogue, and the divergence. Mention them in the
  protocol's header comment.
- `Sources/CumulusData/Model+Write.swift` — call the hooks in `create` and
  `save`; reword both doc comments (order of steps, what `self` holds
  after a throw, `- Throws:` gains "whatever a hook throws").
- `Sources/CumulusData/WriteContext.swift` — doc comment only: say the
  hooks receive it. No code change.
- `Tests/CumulusDataTests/HookIntegrationTests.swift` — new. Two suites:
  the Mongo-backed one and a small pure one (see Test Strategy).
- `docs/issues/m2/README.md` — tick **only** the `#205` line in the
  Progress checklist. Another session edits this file for #208; touch no
  other line, including the Drafts table row.
- `docs/plans/issue-205.md` — this plan.

Not touched: anything under `Sources/CumulusCore` (the #208 session is
working there), `Sources/CumulusDataMacros`, `Model+Insert.swift` (its
comment already says nothing runs around an insert),
`ValidationRule.swift`, `ValidationErrors.swift`, `Package.swift`.

## Order of Operations

1. **Add the requirements and defaults** in `Model.swift`:

   ```swift
   mutating func beforeValidation(_ write: WriteContext) async throws
   mutating func beforeSave(_ write: WriteContext) async throws
   mutating func beforeCreate(_ write: WriteContext) async throws
   ```

   with `public mutating func … {}` defaults in `extension Model`. Verify:
   `swift build` passes and every existing test still passes with no
   edits — every existing model compiles unchanged (ADR 0026
   Consequences).
2. **Call them from `create(on:)`**, on `self`, in ADR 0026 decision 1's
   order:
   1. `try await beforeValidation(write)`
   2. the existing validation step (it now reads the hook's output)
   3. `try await beforeSave(write)`
   4. `try await beforeCreate(write)`
   5. the existing copy-stamp-write-assign block, unchanged.

   The copy is taken **after** the hooks, so it carries their changes.
3. **Call them from `save(on:)`**: steps 1 to 3 and 5; never
   `beforeCreate`. `WriteContext.operation` is already `.update` there.
4. **Reword the doc comments** per interpretation 1. `delete` and
   `insert` gain no calls; `delete`'s comment already says "nothing runs
   around the delete".
5. **Write the tests** (below). Each acceptance criterion maps to a named
   case.
6. `swift format` (the repo's `.swift-format`), then `bin/check`. State
   the result in the PR body. Warnings are errors.
7. Tick the `#205` line in `docs/issues/m2/README.md` in the same PR.

## Test Strategy

Swift Testing, in one new file, following the idioms of
`ValidationIntegrationTests.swift` and `WriteIntegrationTests.swift`:
`@testable import CumulusData`, file-private `@Model` probes in
collections only this suite writes, a `withHooks { db in … }` wrapper that
drops them before and after and runs `IndexPreparer.prepare`, time pinned
with `db.withClock { t1 }`, sentinel titles to switch behaviors on, and

```swift
@Suite("Hook integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() })
```

so it skips cleanly without Mongo. No mocked driver.

**Test-side fixtures (test code, not framework):**

- `private enum Slug` with `static var format: Regex<Substring>` (computed,
  ADR 0030 decision 2) and a `unique(from:excluding:on:)` for the probe
  that ports `generate_slug`: base = `title.parameterized`; candidates
  `base`, `base-1`, `base-2`, …; first one for which
  `Probe.where(\.slug == candidate, \.id != id).exists(on: db)` is false.
  Keep the candidate naming in a pure function so the pure suite can
  check it.
- `Probe` (`hook_probe`): `id`, `title`, `slug`, `bodyPlain`,
  `readingTimeMinutes: Int = 0`, `expiresAt: Date?`, `createdAt`,
  `updatedAt`; `Index(\.slug, unique: true)`; validations `.presence(\.title)`,
  `.presence(\.slug)`, `.format(\.slug, Slug.format, …)`, `.unique(\.slug)`
  and a `.custom` that records. Hooks:
  - `beforeValidation`: slug rule exactly as Prose's condition (slug
    blank including whitespace-only, title present);
  - `beforeSave`: reading time from `bodyPlain`;
  - `beforeCreate`: `if expiresAt == nil { expiresAt = write.now + 14 days }`.
- A recorder: a file-private `Mutex<[String]>` (the idiom already used in
  `SeedIntegrationTests.swift`; `Synchronization` is available on macOS 15
  and Linux), cleared by `withHooks`. Each hook and the `.custom` rule
  append `"<phase> <operation>"`. The suite is `.serialized` and is the
  only user.
- `struct Boom: Error, Equatable` carrying a payload, thrown by a hook on
  a sentinel title, so "propagates unchanged" compares the value.

**Cases, by acceptance criterion:**

1. *Order.*
   - `create` records exactly `beforeValidation create`, `validate
     create`, `beforeSave create`, `beforeCreate create`.
   - The write comes last: `beforeCreate` also records
     `Probe.count(on: write.db)` (0) and its own `updatedAt` (still the
     given value, so stamping follows the hooks); the stored document
     afterwards has `updatedAt == t1`.
   - A validation failure records only `beforeValidation`, `validate`;
     `beforeSave` and `beforeCreate` do not run.
2. *Mutation persisted.*
   - Blank slug, title "Hello World": the stored and returned slug is
     `hello-world`, it passed `.presence(\.slug)` and `.format`, and the
     returned value equals its reload.
   - Title `"!!!"` (parameterizes to `""`): `ValidationFailed` with "Slug
     can't be blank" — proof the rules read the hook's output.
   - `readingTimeMinutes` and `expiresAt` set by `beforeSave` /
     `beforeCreate` are stored; `expiresAt == t1 + 14 days`, pinning
     `write.now` to the stamped instant.
   - After a validation failure the caller's value keeps the generated
     slug and is unstamped (ADR 0026 decision 2).
3. *Abort.* For a throw in each of the three hooks on `create`: the error
   is the same `Boom`, the collection count is 0, and no later phase is
   recorded. For a throw in `beforeSave` on `save`: the stored document is
   byte-for-byte what it was (`find` equals the pre-save value).
4. *Update.* `save` records `beforeValidation update`, `validate update`,
   `beforeSave update` and nothing else; `expiresAt` is not reset by a
   save at `t2`; the edit and the recomputed reading time are stored.
5. *Slug rule end to end*, against real collisions:
   - blank slug plus title gives the parameterized title;
   - three posts titled "Hello" get `hello`, `hello-1`, `hello-2`;
   - a user-supplied `hello` when `hello` is taken is not changed and
     fails with "Slug has already been taken"; nothing is written;
   - changing the title of a stored post and saving keeps its slug;
   - blanking the slug of a stored post and saving regenerates it to its
     own base (`hello`, not `hello-1`): the own-`_id` exclusion;
   - a whitespace-only slug is treated as blank; a blank slug with a
     blank title generates nothing and fails presence on both fields.
6. *Paths that run no hooks.* `insert(on:)` of a blank-slug probe stores
   the blank slug and records nothing; `delete(on:)` records nothing.
7. *Defaults and signature leniency.* A second probe with no hooks
   creates and saves (covered already by the #203/#204 suites staying
   green, but assert it once here). A third probe that implements a hook
   as a plain non-`async`, non-`throws` method is still called — this
   pins that the simpler spelling satisfies the requirement.
8. *A hook that writes another collection* (ADR 0026 decision 5, the
   User/Identity shape): `beforeValidation` inserts a companion document
   when `write.operation == .create`; a successful create leaves one, a
   save adds none, and a create that then fails validation leaves the
   orphan (no transactions — this pins the documented behavior, it is not
   a bug).

**Pure suite** (`@Suite("Hook examples")`, same file, no Mongo trait).
The framework change has no pure logic of its own — the hooks need a
`WriteContext`, which needs a connected `Database`. So the pure tests are
limited to the pure halves of the fixtures: slug candidate naming
(`hello`, `hello-1`, `hello-2`) and the reading-time formula at 0, 1, 238
and 239 words (1, 1, 1, 2). Do not pad this suite.

**Existing tests and goldens:** none change. Every existing model takes
the no-op defaults, so the `#expect(post == original)` assertions in
`WriteIntegrationTests` and `ValidationIntegrationTests` still hold. No
template goldens, no generator output and no macro expansion are
affected; `CUMULUS_GENERATOR_BUILD=1` is not required because the CLI
generator does not change. If any existing test needs an edit, that is a
regression — stop and investigate.

## Non-Goals

- **No framework `Slug`**, no `slugged_from`, no uniquifying helper in
  `Sources/`. Test code only. A framework helper needs `/design-api`.
- **No after-callbacks** (`afterCreate`, `afterSave`): M3, ADR 0026
  decision 5.
- **No `Callbacks<M>` builder, no closure lists, no stacked hooks, no
  around callbacks, no `on:`/`if:` options.** One method per phase; a
  model branches on `write.operation` itself.
- **No hooks on `delete` or `insert`**, and no "skip callbacks" switch:
  `insert` already is the raw path.
- **No rollback** of what a hook wrote elsewhere, and no transactions.
- **No copy-and-restore of `self` on failure.** Interpretation 1 is the
  behavior; do not add snapshotting to undo hook mutations.
- **No macro work.** `@Model` emits nothing for hooks; a diagnostic for a
  misspelt hook is out of scope (see Risks).
- **No edits in `Sources/CumulusCore`**: not `Inflections.swift` (its
  `ifEmpty` comment, `parameterized`'s ASCII-only behavior), nothing.
- **No doc cleanup elsewhere**: PRD §4.1 still shows the superseded
  `Callbacks`/`Validate` builder, and `docs/issues/m2/07-odm-callbacks.md`
  is a filed draft. Leave both; ADR 0026 is the authority.
- **No `ValidationErrors.add` fix for non-stored KeyPaths.** It traps;
  ADR 0030 decision 6 assigns that to #212.
- **No `PlainText`, `SecureToken` or body-HTML stripping**: #218 and #209.
- Only the `#205` checklist line in `docs/issues/m2/README.md`.

## Risks

- **A misspelt hook is a silent no-op.** `func beforeSave(write:
  WriteContext)` or `beforeValidate(_:)` compiles and never runs, because
  the default satisfies the requirement. This is inherent to defaulted
  protocol methods (ADR 0026 chose them). Mitigation here: the `///` on
  each requirement shows the exact signature. A macro diagnostic would be
  a separate issue.
- **`self` after a failure** (interpretation 1). A controller that
  re-renders a 422 from the model, not the draft, would show a generated
  slug the user did not type. ADR 0026 decision 2 intends that. If review
  disagrees for non-validation failures, the alternative (run hooks on a
  copy, assign on success and on `ValidationFailed`) is a contained
  change in `Model+Write.swift` plus two test expectations.
- **Uniquifying is a read-then-write race.** Two concurrent creates can
  both pick `hello-1`; the unique index refuses one and #204's mapping
  turns that into "Slug has already been taken". That is the designed
  backstop (ADR 0026 decision 6) and is already tested by #204; do not
  add a retry loop.
- **`parameterized` is not Rails' `parameterize`.** It drops non-ASCII
  letters instead of transliterating ("Café" gives `caf`, Rails gives
  `cafe`). It lives in CumulusCore and is out of scope here; #218 should
  check it against Prose's real titles and file a gap if it matters.
- **Swift 6 strict concurrency.** Calling a `mutating async` requirement
  on `self` inside a `mutating async` extension method is ordinary, but
  warnings are errors; if the test recorder draws a concurrency
  diagnostic, keep the `Mutex` and do not reach for `@unchecked Sendable`
  or `nonisolated(unsafe)`.
- **Shared file.** `docs/issues/m2/README.md` is edited concurrently by
  the #208 session; a one-line tick keeps the merge trivial.

## Complexity Assessment

**medium** — the source change is three defaulted requirements and three
call sites on a path that already exists, with no new types and no ADR
work; the weight is the integration suite and getting the
value-after-failure semantics and their documentation exactly right. The
`complexity:high` label predates #203/#204 and ADR 0026, which removed the
builder, the after-callbacks and the write path from this issue.
