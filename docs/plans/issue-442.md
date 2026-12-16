# Issue #442: ODM: encrypted fields for stored secrets (per the ADR from draft 05)

Planned against `origin/master` at `e898a5e` (2026-12-16). The governing
design is the accepted ADR `docs/adr/0073-encrypted-fields.md`. Read it in
full before writing code; this plan does not repeat its reasoning, only
what to build and what the ADR leaves open.

## Understanding

Build the ADR 0073 surface, nothing more:

- **CumulusData:** a public field type `EncryptedString` (a `Codable`
  single string holding only ciphertext), `Model.decrypt(_:with:)` in two
  overloads (non-optional and optional field), and a typed error
  `DecryptionFailed`.
- **CumulusCore:** `app.cumulus.secrets.configureEncryption()`, which reads
  `ENCRYPTION_KEY`, derives an AES-256 key with HKDF and stores it; a new
  `SecretsError.sameAsSecretKeyBase(variable:)`; a `package` seal/open
  cipher that CumulusData calls.
- **One trap** in `Condition.path(_:)` for a KeyPath whose value type is
  `EncryptedString` or `EncryptedString?`.
- Tests from ADR decision 8, `///` docs, a cumulus-conventions section,
  and the ledger tick.

The issue body's section "Changes from the accepted M5 ADRs (2026-12-15)"
overrides its earlier text. In particular: the type is `EncryptedString`
(not `Encrypted<String>`); the key is `ENCRYPTION_KEY` (not
`SECRET_KEY_BASE`); a query on an encrypted field **traps** (no
compile-fail test for queries); a stored plain string is rejected at
`decrypt`, not at load; there is **no rotation** and so no
`rotatedKeyStillDecrypts` test.

The issue can be implemented as written. Nothing is missing as a
prerequisite: #432 (the ADR) is closed, and `Crypto` is already reachable
(`Sources/CumulusCore/Security/Secrets.swift` does `import Vapor` and uses
`HKDF<SHA256>` and `SymmetricKey` at lines 100-104; Vapor re-exports
`Crypto`). No dependency is added.

### Facts verified while planning (do not re-derive)

Probed with Swift 6.4.4 on macOS, 2026-12-16. **None of these was probed on
Swift 6.2 / Linux**; step 9 does that.

1. **Redaction works as the ADR says.** A struct that is
   `CustomDebugStringConvertible` (returning `EncryptedString([redacted])`)
   and `CustomReflectable` with no children, and is *not*
   `CustomStringConvertible`, prints the redacted marker from `print`,
   `"\(value)"`, `String(describing:)`, `String(reflecting:)`,
   `debugPrint` and `dump`. A struct that holds one (and an optional one)
   prints `secret: EncryptedString([redacted])` and
   `opt: Optional(EncryptedString([redacted]))` from `print`,
   `String(reflecting:)` and `dump`.
2. **`JSONEncoder` writes the stored `v1:` string** for a single-value
   `Codable`. That is ciphertext, which the ADR allows; the test asserts
   "no plaintext", not "no field".
3. **`type(of: keyPath).valueType`** on a `PartialKeyPath<M>` parameter
   compares correctly: `== EncryptedString.self` for a non-optional
   field, `== EncryptedString?.self` for an optional one, `false` for a
   `String` field.
4. **`DecryptionFailed`'s shape compiles only one way.** The ADR gives it
   `public let reason: Reason` *and* makes it an `AbortError`, whose
   requirement is `var reason: String { get }`. Probed against a
   protocol with the same default extension as Vapor's
   (`.build/checkouts/vapor/Sources/Vapor/Error/AbortError.swift:13-34`):
   the stored `reason: Reason` and the protocol extension's default
   `reason: String` coexist, and through `any AbortError` the value read
   is the default, `status.reasonPhrase` = `"Internal Server Error"`.
   Adding an explicit `public var reason: String` to the struct is
   `error: invalid redeclaration of 'reason'`. **So: do not declare a
   `String` `reason`.** This is also what makes the ADR's "its reason is
   not shown to the client" true: Vapor's `ErrorMiddleware` puts
   `abort.reason` in the JSON body and in its log line
   (`ErrorMiddleware.swift:30-31`, `Logger+Report.swift:28-31`), and both
   get `"Internal Server Error"`.
5. **The view refusal already exists.** Typechecking
   `buffer.text(x)` and `buffer.escaped(x)` against the real
   `Sources/CumulusView` with `x` a non-`CustomStringConvertible` struct
   named `EncryptedString` gives, on 6.4:
   `error: instance method 'text' requires that 'EncryptedString' conform to 'CustomStringConvertible'`
   (same for `escaped`). For an optional value `buffer.text(optional)`
   the wording is different: `no exact matches in call to instance method
   'text'`. The fixture therefore marks the **non-optional `text`** line.
6. **Every caller of `Condition.path(_:)`** (grep, 2026-12-16):
   `Condition.swift` (operators and factories), `FieldUpdate.swift`
   (`set`, `unset`, `increment`…), `Query.swift:131` (`sort`),
   `Query+Terminals.swift:101,119`, `Index.swift:65,118,126`,
   `ValidationRule.swift:48` (the private init behind `presence`,
   `length`, `format`), `:237-286` (`unique`),
   `ValidationErrors.swift:34,54` (`errors[\.field]`, `errors.add(\.field, …)`).
   `Model+Write.swift:162` (`readonlyFields`) calls `fieldPath` directly
   and is **not** affected. See open question 1.
7. The `==` operators and `sort` resolve the path **before** they encode
   the value (`Condition.swift:196-225`, `Query.swift:129-131`), and the
   `== nil` and `sort` overloads are unconstrained generics, so all four
   shapes the ADR lists reach the trap.
8. `CumulusDataTests` does not depend on `CumulusQueue` directly;
   `CumulusQueueTests` depends on `CumulusQueue`, `CumulusData`,
   `CumulusCore` and `CumulusTesting` (`Package.swift`). See open
   question 5.
9. prose-rails at `c176ff7` (`app/models/webhook.rb`,
   `app/models/site_setting/activity_pub_configuration.rb`): neither
   model validates, queries, sorts or indexes its encrypted attribute.
   The ADR's account of Prose is accurate.
10. This worktree has no `.build/debug`. Run `swift build` first; the
    compile-fail harness and `DriverBoundaryTests` read `.build`.

### Open questions (the ADR is silent or in tension; do not invent beyond the planned reading)

Each has the reading this plan uses. Put all of them in the PR body so the
owner can overrule one without re-reading the diff.

1. **`presence`, `errors.add`, `errors[…]` and `Index` on an encrypted
   field also trap.** ADR decision 6 puts the check in `Condition.path(_:)`
   and its Consequences section says "`Condition.swift`: the trap in
   `path(_:)`". Decision 5 says "`presence` on the optional checks only
   `nil`", which reads as if `presence(\.activityPubPrivateKey)` were
   usable. It is not: `ValidationRule`'s private init resolves its path
   through `Condition.path` (fact 6), so the rule traps when the model's
   `validations` are first built. **Planned reading:** follow decision 6
   and the Consequences literally (one check, in `path(_:)`), let those
   callers trap, and word the message so it is true for every caller
   (step 4). Prose validates neither field (fact 9), so no named need
   pulls a carve-out. Do **not** add a second, non-trapping resolver for
   validation; if the owner wants `presence` on an encrypted field, that
   is a follow-up issue.
2. **A KeyPath that is not a stored field, passed to
   `EncryptedString.init(_:for:of:with:)` or `decrypt`.** For example a
   computed property of type `EncryptedString`, or `\.glaze?.secret`
   (through an optional `@Embedded`, whose type is `EncryptedString?`).
   The ADR does not say. **Planned reading:** a programmer error that
   traps with a message naming the model, as every path-taking API does
   (ADR 0013 §2, ADR 0021). It is not a `DecryptionFailed` and not a
   thrown error.
3. **`SecretsError.missing`'s text says "needs it to sign cookies"**
   (`SecretsError.swift:23`). For `ENCRYPTION_KEY` that is false.
   **Planned reading:** the purpose clause depends on the variable (step
   1); the `SECRET_KEY_BASE` text stays byte-identical. No existing test
   pins that clause (grep: only `SecretsError.swift` contains "to sign
   cookies").
4. **`App assets build`.** The ADR says only "reads nothing".
   **Planned reading:** `configureEncryption()` stores a "skipped" state
   and returns; `EncryptedString.init` and `decrypt` then throw
   `SecretsError.notConfigured(feature: "EncryptedString")`, exactly as
   when the call was never made.
5. **Where `encryptedFieldInJob` lives.** The ADR says "in
   `CumulusDataTests`", but that target does not depend on `CumulusQueue`
   (fact 8), and adding the dependency to prove one case is not worth a
   manifest change. **Planned reading:** a new file in
   `CumulusQueueTests`. `Package.swift` does not change.
6. **What `sameAsSecretKeyBase` compares with.** **Planned reading:** the
   raw value of the `SECRET_KEY_BASE` environment variable, read in the
   same call, compared only outside development and testing. It does not
   depend on whether or in what order `configure()` was called. An unset
   `SECRET_KEY_BASE` never equals anything.
7. **The request-path log line carries no detail.** Because of fact 4,
   Vapor logs `"Internal Server Error"` for a `DecryptionFailed` thrown in
   a request, not the model, field and id. The detail is in
   `description`, which a job failure record and any `"\(error)"` show.
   The ADR accepts this implicitly ("its reason is not shown to the
   client") and says decryption belongs in jobs and signers, not
   controllers. **Planned reading:** leave it; add no logging hook. State
   it in the `///` doc.
8. **"The loss is documented in … the README's deploy notes"** (issue
   body). ADR 0073 "What the build and port issues need" assigns the
   README row and the loss note to **#477**. **Planned reading:** this
   issue documents the loss in the `///` of `configureEncryption()` and in
   the skill section; it edits no README and no deploy template.
9. **Empty plaintext.** The ADR does not forbid `""`. **Planned
   reading:** it encrypts and round-trips (the sealed box is exactly 28
   bytes, the minimum `decrypt` accepts). No validation is invented.

## Milestone

M5 (docs/PRD.md §5; ledger `docs/issues/m5/README.md`, wave 2, line
`- [ ] #442 (15-odm-encrypted-fields)`).

The Prose need, from ADR 0073 "Pulling need": Prose stores two secrets the
app generates per record and so cannot take from the environment — each
outgoing webhook's signing secret (`app/models/webhook.rb:13`, consumed by
port issue #469) and the ActivityPub private key
(`app/models/site_setting/activity_pub_configuration.rb:7`, consumed by
port issue #473).

## ADR Coverage

**ADR 0073** (accepted 2026-12-15, extends 0029 decision 1, 0041 decision 1
and 0013) covers every new app-developer-facing name: `EncryptedString`
and its two inits, `Model.decrypt(_:with:)` (two overloads),
`DecryptionFailed` and its `Reason`, `Secrets.configureEncryption()`, and
`SecretsError.sameAsSecretKeyBase(variable:)`. No `/design-api` run is
needed.

Coverage is complete for the API. The nine open questions above are
behavioural gaps, not missing API; none blocks the build. Do not edit the
ADR (accepted ADRs are not amended; see `docs/adr/README.md`). If the owner
overrules a planned reading, that is an `extends` record, not an edit.

## Files to Touch

Source:

- `Sources/CumulusCore/Security/SecretsError.swift` — add
  `case sameAsSecretKeyBase(variable: String)`; make `.missing`'s purpose
  clause and `.notConfigured`'s remedy depend on the variable/feature so
  the `ENCRYPTION_KEY` / `EncryptedString` texts name
  `configureEncryption()` and say nothing false; update the type's `///`.
- `Sources/CumulusCore/Security/Secrets.swift` — add public
  `configureEncryption()`, a `package` seam
  `configureEncryption(reading:secretKeyBase:)`, the encryption state in
  `app.storage` under its **own** storage key, the fixed development key,
  the HKDF derivation, and the `package` seal/open cipher with its small
  `package` error type.
- `Sources/CumulusData/EncryptedString.swift` — **new**. The type, its
  `Codable`, redaction conformances, the two inits, the `Model.decrypt`
  overloads, and the internal associated-data builder.
- `Sources/CumulusData/DecryptionFailed.swift` — **new**. The typed error.
- `Sources/CumulusData/Condition.swift` — the trap in `path(_:)` (lines
  37-44) and one sentence in the type's `///`. Nothing else in this file.

Tests:

- `Tests/CumulusCoreTests/SecretsEncryptionTests.swift` — **new**. Boot
  tests for `configureEncryption` and unit tests for the cipher and the
  new error texts. A new file, not `SecretsTests.swift`, to stay out of
  the way of parallel sessions.
- `Tests/CumulusDataTests/EncryptedStringTests.swift` — **new**. The
  no-Mongo cases.
- `Tests/CumulusDataTests/EncryptedStringIntegrationTests.swift` —
  **new**. The Mongo cases; skips cleanly without a server.
- `Tests/CumulusDataTests/ConditionTrapTests.swift` — add the
  encrypted-field trap cases and their private model.
- `Tests/CumulusDataTests/CompileFail/view-encrypted-string.swift` —
  **new** fixture.
- `Tests/CumulusDataTests/CompileFailTests.swift` — one `@Test` for the
  fixture and one line in the suite's doc comment.
- `Tests/CumulusQueueTests/EncryptedFieldJobTests.swift` — **new**.
  `encryptedFieldInJob`.

Docs:

- `.claude/skills/cumulus-conventions/SKILL.md` — a new
  `### Encrypted fields (ADR 0073)` subsection at the end of
  "## ODM idioms", self-contained so it merges cleanly beside other M5
  sections.
- `docs/issues/m5/README.md` — tick `- [ ] #442 (15-odm-encrypted-fields)`
  (one line), in the same PR.

**Not touched** (and must stay untouched): `Package.swift`,
`Sources/CumulusData/Query+Terminals.swift` (issue #480 is editing it),
`Sources/CumulusData/Model+Write.swift`, `Sources/CumulusDataMacros/*`,
`Sources/CumulusData/ValidationRule.swift`, `ValidationErrors.swift`,
`Index.swift`, `FieldUpdate.swift`, `Query.swift`,
`Sources/cumulus/*` (the CLI and its templates), any `README.md`,
`Tests/CumulusCoreTests/SecretsTests.swift`, `Sources/CumulusFixtures/*`.

## Order of Operations

0. `git fetch origin && git rebase origin/master`, then `swift build`
   (this worktree has no build products). Confirm
   `Sources/CumulusData/Condition.swift` lines 37-44 still read as quoted
   in step 4; other M5 sessions are active.

1. **`SecretsError`** (`SecretsError.swift`).
   - Add `case sameAsSecretKeyBase(variable: String)`. Its description
     names the variable, says it must differ from `SECRET_KEY_BASE` and
     why in one clause (changing `SECRET_KEY_BASE` to sign everyone out
     must not make stored secrets unreadable), and names
     `openssl rand -hex 64`. It never contains a value.
   - `.missing`: keep the existing sentence byte-for-byte when
     `variable == "SECRET_KEY_BASE"`. For any other variable say what it
     is for truthfully ("needs it to encrypt `EncryptedString` fields").
     Keep "at least 32 bytes" and "openssl rand -hex 64" in both; the
     existing `errorText` test pins them.
   - `.notConfigured`: keep the existing sentence byte-for-byte for every
     feature except `"EncryptedString"`. For that one, name
     `try app.cumulus.secrets.configureEncryption()` and `ENCRYPTION_KEY`.
     The existing `notConfiguredText` test (features `StartFormToken`,
     `SignedMessage`) must pass unchanged.
   - Verify: `swift test --filter SecretsTests` still passes with no edit
     to that file.

2. **`Secrets.configureEncryption`** (`Secrets.swift`).
   - `public func configureEncryption() throws` reads
     `Environment.get("ENCRYPTION_KEY")` and
     `Environment.get("SECRET_KEY_BASE")` and calls the seam.
   - `package func configureEncryption(reading value: String?, secretKeyBase: String?) throws`
     — `package`, not `internal`, because the Mongo test `otherKeyFails`
     in `CumulusDataTests` needs a second key and that target does not
     `@testable import CumulusCore`. Order of work, mirroring
     `configure(reading:)` (lines 64-91):
     1. already configured → return (calling it twice is harmless);
     2. `AssetBootHandler.isAssetsCommand(application.environment.arguments)`
        → store the skipped state, log at debug, return, reading nothing;
     3. development or testing → the fixed key
        `"cumulus-development-and-testing-only-encryption-key-is-public-never-use-it-in-production"`
        (ADR decision 2, exact string), never looking at `value`;
     4. otherwise: unset or empty → `.missing(variable: "ENCRYPTION_KEY", environment:)`;
        under 32 UTF-8 bytes → `.tooShort(variable: "ENCRYPTION_KEY", bytes:)`;
        equal to a non-nil `secretKeyBase` → `.sameAsSecretKeyBase(variable: "ENCRYPTION_KEY")`.
   - Derivation: `HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(value.utf8)), info: Data("cumulus encrypted field".utf8), outputByteCount: 32)`
     — the same call as `cookieKey(from:)` with a different `info`.
   - State: a new private storage key beside `SecretsStateKey`, with its
     own small enum (ready with the derived key / skipped). **Do not add
     an associated value to `SecretsState.ready`**: that case is matched
     at several sites and the two calls are independent (an app may call
     either without the other).
   - It installs no middleware and does not interact with `routes(_:)`.
   - The cipher, `package`, on `Secrets` (ADR Consequences: "the
     `package` cipher (seal and open with associated data)"):
     - seal: plaintext bytes + associated-data bytes →
       `AES.GCM.seal(_:using:nonce: AES.GCM.Nonce(), authenticating:)`'s
       `combined` bytes (nonce ‖ ciphertext ‖ tag). Throws
       `SecretsError.notConfigured(feature: "EncryptedString")` when the
       state is absent or skipped.
     - open: combined bytes + associated-data bytes → plaintext bytes.
       Throws the same `notConfigured`; otherwise a small `package` error
       with exactly two cases that CumulusData maps one-to-one onto
       `DecryptionFailed.Reason`: *malformed* when
       `AES.GCM.SealedBox(combined:)` refuses the bytes (fewer than 28),
       *not authentic* when `AES.GCM.open` throws. No other error escapes
       and nothing traps on any input.
     - Keep `SymmetricKey` and every `Crypto` type inside CumulusCore;
       the `package` functions take and return `Data`.
   - `///` on `configureEncryption()`: what it turns on, the Rails
     analogue (`config.active_record.encryption.primary_key`), the
     development/testing key, the three refusals, the assets exemption,
     "calling it twice is harmless", that generated apps do not call it,
     and the **loss note** from ADR decision 7 (no rotation; back the
     variable up with the database; what the operator regenerates when it
     is lost). Also update the `secrets` namespace's `///` (lines 5-8) to
     mention the second key.
   - Verify: step 6's CumulusCore tests.

3. **`DecryptionFailed`** (`DecryptionFailed.swift`, new). Exactly the ADR
   surface: `public struct DecryptionFailed: AbortError, Sendable, CustomStringConvertible`
   with `public enum Reason: Sendable { case malformed, notAuthentic }`,
   `public let model: String`, `field: String`, `id: ObjectID`,
   `reason: Reason`, a `package` init, `status` = `.internalServerError`,
   and `description`.
   - `model` is `"\(M.self)"`; `field` is the BSON path string
     (`M.fieldPath(field)`'s `.string`), not `"\(keyPath)"` — KeyPath
     descriptions differ between macOS and Linux.
   - `description`, in the ADR's shape:
     `"Webhook.signingSecret of <id hex> did not decrypt (not authentic): the encryption key changed, or the stored value was altered or copied from another document"`,
     and for `.malformed` a cause clause that is true of every malformed
     case (the stored value is not in the `v1:` format — for example a
     plain string written by hand). Never a value, plaintext or
     ciphertext.
   - **Do not declare `var reason: String`** (fact 4). Say in the `///`
     that the HTTP answer and Vapor's log line carry only "Internal Server
     Error" and the detail is in `description`.

4. **`EncryptedString` and `Model.decrypt`** (`EncryptedString.swift`,
   new).
   - One stored property: the stored string. No plaintext, ever.
   - `Codable` as a single string. `init(from:)` accepts **any** string
     and checks nothing (lazy, ADR decision 3); a non-string fails to
     decode as any type mismatch does. `encode(to:)` writes the string.
   - `Equatable` synthesized (compares ciphertext).
   - `CustomDebugStringConvertible` → `"EncryptedString([redacted])"`;
     `CustomReflectable` → a mirror with no children. **Not**
     `CustomStringConvertible`; say why in a comment (fact 5: that is what
     makes `{ webhook.signingSecret }` not compile).
   - Two public inits, `for field: KeyPath<M, EncryptedString>` and
     `KeyPath<M, EncryptedString?>`, both
     `(_ plaintext: String, for:, of id: ObjectID, with secrets: Application.Cumulus.Secrets) throws`.
     Resolve the path with **`M.fieldPath(field)` directly — never
     `Condition<M>.path`, which will trap on this very field after step
     5.** A `nil` path is a `preconditionFailure` naming the model (open
     question 2). Build the associated data, seal, store
     `"v1:" + base64(combined)` (standard base64, not URL-safe).
   - Associated data, one internal function used by init and decrypt:
     `"cumulus encrypted field\0" + M.collection + "\0" + fieldPath + "\0" + id.hexString`,
     as UTF-8.
   - `Model.decrypt(_:with:)`, two overloads. The optional one returns
     `nil` for a `nil` field without touching the secrets. Otherwise:
     strip `v1:` (absent → `.malformed`); base64-decode with the default
     strict options (failure → `.malformed`); open with the model's own
     collection, path and `id`; map the cipher's two errors onto
     `.malformed` / `.notAuthentic`; decode the plaintext as UTF-8 with a
     **failable** decode (invalid UTF-8 → `.malformed`, never U+FFFD
     substitution). `SecretsError.notConfigured` propagates unchanged.
   - `///` on every public declaration. On the type: Rails analogue
     `encrypts :attr, deterministic: false`; the divergence (no
     transparent attribute; bound to collection, field and id; no
     deterministic mode, rotation or queries); mint the id before
     encrypting; `Equatable` compares ciphertext so two encryptions of one
     secret are unequal; decrypt at the point of use, never in a
     controller that renders; never a property of a form struct (a client
     could submit an old ciphertext back); a query, sort, update, index
     or validation rule on it traps; when **not** to use one.
   - Verify: `swift build` warning-free; step 6's unit tests.

5. **The trap** (`Condition.swift`, `path(_:)`). After the existing
   `guard let path` succeeds, compare `type(of: keyPath).valueType` with
   `EncryptedString.self` and `EncryptedString?.self` and
   `preconditionFailure` on a match. Resolving first means the message can
   name the BSON path, which is stable across platforms. The message must
   be true for **every** caller in fact 6, so it must not say "query"
   alone. Use this wording (the tests pin its first clause):

   `"<Model>.<path> is an EncryptedString: it cannot be queried, sorted, updated, indexed or validated by KeyPath — a random-nonce ciphertext matches nothing. Encrypted fields are written only by create and save (ADR 0073 decision 6)"`

   Add one sentence to `Condition`'s `///` saying so. A KeyPath that does
   not resolve keeps today's message unchanged.
   - Verify: `swift test --filter ConditionTrapTests` (existing two cases
     unchanged, new ones green).

6. **Tests** — see Test Strategy for every case. Write the CumulusCore
   boot/cipher suite right after step 2, the unit suite after step 4, the
   trap cases after step 5, then the Mongo suite, the queue case and the
   compile-fail fixture.

7. **Skill section** (`SKILL.md`, end of "## ODM idioms"):
   `### Encrypted fields (ADR 0073)`. Cover, briefly: the two `configure`
   lines; declaring `var signingSecret: EncryptedString` (and the optional
   form); mint the id, then `try EncryptedString(secret, for:of:with:)`;
   `try model.decrypt(\.field, with: job.application.cumulus.secrets)` at
   the point of use only; what traps; what does not compile (rendering
   it); what the error is and that the document still loads; no rotation
   and what losing `ENCRYPTION_KEY` costs; and **when not to use one** — a
   secret that can live in the environment (an operator-typed API key)
   should be an environment variable; never in a form struct; never put
   the plaintext in the flash.

8. **Ledger:** tick `- [x] #442 (15-odm-encrypted-fields)` in
   `docs/issues/m5/README.md`.

9. **Gate.** `swift format lint` (fixtures under `Tests/` are linted
   too), `bin/check`, and state the result in the PR body. Then the Linux
   probe CLAUDE.md asks for, because CI is off: in a `swift:6.2-noble`
   container on its native filesystem run
   `swift build` and
   `swift test --filter 'SecretsEncryptionTests|EncryptedString|ConditionTrapTests|CompileFailTests'`.
   Three things are unverified on 6.2 and this run settles them: the
   view fixture's diagnostic names both `EncryptedString` and
   `CustomStringConvertible`; `valueType` compares the same way; the
   stored/default `reason` pair in `DecryptionFailed` compiles. The CLI
   generator does not change, so
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` is not
   required.

## Test Strategy

Swift Testing throughout. Development and testing use the fixed key, so no
test sets an environment variable. Test names below are the ADR decision 8
names; keep them so the threat table maps one-to-one.

Building values without a seam: because decoding is lazy, a test makes an
arbitrary `EncryptedString` with
`JSONDecoder().decode(EncryptedString.self, from: Data("\"…\"".utf8))`
and reads the stored string back with `JSONEncoder`. No test-only
initializer is needed; do not add one.

**`Tests/CumulusCoreTests/SecretsEncryptionTests.swift`** — suite
"Secrets encryption" (`@testable import CumulusCore`; no Mongo):

- `localEnvironmentsUseTheFixedKey` (arguments: testing, development) —
  `configureEncryption(reading: nil, secretKeyBase: nil)` succeeds; a
  seal then open round-trips.
- `otherEnvironmentsRefuse` (arguments: production, staging × `nil`, `""`,
  31 bytes) — `.missing(variable: "ENCRYPTION_KEY", environment:)` /
  `.tooShort(variable: "ENCRYPTION_KEY", bytes: 31)`, the shape of
  `SecretsTests.otherEnvironmentsRefuse`.
- `sameAsSecretKeyBaseRefuses` — production, the same 32-byte value for
  both → `.sameAsSecretKeyBase(variable: "ENCRYPTION_KEY")`; a different
  value boots; `secretKeyBase: nil` boots.
- `sameValueIsFineInDevelopment` — development with equal values does not
  throw (the variable is never read).
- `thirtyTwoBytesBoots` — production with a 32-byte value.
- `assetsBuildReadsNothing` — `.production(["App", "assets", "build"])`,
  `reading: nil` does not throw; seal then throws
  `.notConfigured(feature: "EncryptedString")`.
- `notConfiguredThrows` — no call at all: seal and open both throw
  `.notConfigured(feature: "EncryptedString")`.
- `secondCallIsHarmless` — a second call with a different value changes
  nothing (a value sealed before still opens).
- `independentOfConfigure` — `configureEncryption` without `configure()`
  works, and `configure()` without `configureEncryption` leaves
  encryption not configured.
- `errorTexts` — `.missing`/`.tooShort` for `ENCRYPTION_KEY` contain the
  variable, "at least 32 bytes", "openssl rand -hex 64", and do **not**
  contain "sign cookies"; `.sameAsSecretKeyBase` contains both variable
  names; `.notConfigured(feature: "EncryptedString")` contains
  `configureEncryption()` and `ENCRYPTION_KEY`; no text contains a value
  passed in.
- Cipher unit cases: open with different associated data → not
  authentic; fewer than 28 bytes (0, 27) → malformed; 28 random bytes →
  not authentic; two seals of the same input differ.

`Tests/CumulusCoreTests/SecretsTests.swift` is not edited and must pass
unchanged — that is the proof the `SECRET_KEY_BASE` texts did not move.

**`Tests/CumulusDataTests/EncryptedStringTests.swift`** — suite
"EncryptedString" (no Mongo; a bare `Application` in `.testing` with
`configureEncryption()`; two private `@Model`s with different collections,
one with two `EncryptedString` fields and one with an optional field):

- `roundTripsWithoutADatabase` and `emptyStringRoundTrips`.
- `sameValueEncryptsDifferently` — two encryptions of one plaintext for
  the same field and id have different stored strings, are `!=`, and both
  decrypt.
- `storedFormIsVersionedBase64` — stored string starts `v1:` and the
  rest base64-decodes to plaintext length + 28 bytes.
- `tamperedCiphertextFails` (arguments: nonce byte 0, ciphertext byte 12,
  last tag byte) — flip one bit, re-encode, decrypt → `DecryptionFailed`
  with `.notAuthentic`. Use a non-empty plaintext so byte 12 is
  ciphertext. The test returning at all is the "never a trap" proof.
- `ciphertextBoundToField` — a value made for field A, placed in field B
  of the same model and id → `.notAuthentic`.
- `ciphertextBoundToDocument` — same field, another id → `.notAuthentic`.
- `ciphertextBoundToCollection` — a value from model 1 placed in model
  2's field, **with the same id and a field of the same BSON name on
  both models**, so the collection is the only difference →
  `.notAuthentic`. (Without equal names and ids the test would pass on a
  mutant that drops the collection from the associated data.)
- `malformedValuesAreRejected` (arguments: `"abc"`, `""`, `"v1:"`,
  `"v1:not base64!"`, `"v1:"` + base64 of 27 bytes, `"v2:"` + a valid
  body) → `.malformed`; plus valid encryption of non-UTF-8 bytes (seal
  `[0xFF, 0xFE]` through the `package` cipher with the right associated
  data) → `.malformed`.
- `optionalNilDecryptsToNil` — also with encryption **not** configured,
  proving `nil` needs no key.
- `notConfiguredThrows` — init and decrypt throw
  `SecretsError.notConfigured(feature: "EncryptedString")` on an app that
  never called `configureEncryption`.
- `encryptedValueIsRedacted` — for the value and for a model holding it
  (and an optional one): `"\(x)"`, `String(describing:)`,
  `String(reflecting:)`, `dump(_:to:)` output and `debugPrint(_:to:)`
  output contain neither the plaintext nor the stored string (nor its
  base64 body), and the value's forms equal
  `EncryptedString([redacted])`.
- `decryptionFailedNamesNoValue` — the description contains the model
  name, the field path and the id's hex, and neither plaintext nor
  ciphertext; pin both reasons' descriptions.
- `decryptionFailedIsA500WithoutDetail` — `status == .internalServerError`
  and `(error as any AbortError).reason == "Internal Server Error"`
  (fact 4).
- `encryptedValueNotInJSON` — `JSONEncoder` output of a model contains no
  plaintext; decoding it back gives an equal model that still decrypts.
- `equalityComparesCiphertext` — a value equals itself after a JSON round
  trip.

**`Tests/CumulusDataTests/EncryptedStringIntegrationTests.swift`** —
suite "EncryptedString integration", `.serialized`,
`.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }`,
following `ReadonlyFieldsIntegrationTests.swift` (`withApp`,
`app.cumulus.database.connect(to: TestDatabase.url)`, drop the
collections before and after each case, on the failure path too). The
suite is the **only writer** of its collections; name them uniquely
(`encrypted_probe_hooks`, `encrypted_probe_settings`). Real server, no
mocked driver.

- `roundTrip` — `create`, load with a query terminal, `decrypt` gives the
  plaintext; then assign a new `EncryptedString`, `save`, reload, decrypt
  gives the new one (the regenerate path).
- `optionalRoundTrip` — a document created with the optional field `nil`
  has no such key in the raw document and reads `nil`; a raw document
  inserted without the key reads `nil`; set, save, reload, decrypt.
- `storedValueIsCiphertext` — read the raw document through
  `db.mongo[collection]`; the field is a BSON string starting `v1:`, and
  the plaintext's UTF-8 bytes occur nowhere in the raw document's bytes.
  Use a distinctive plaintext (not a substring of any other field, key or
  the collection name).
- `plaintextInDocumentRejected` — raw-write `"abc"` into the field; the
  document **loads**; `decrypt` throws `.malformed`.
- `otherKeyFails` — app 1 (testing, fixed key) creates the document. App
  2 is `Environment(name: "production", arguments: ["App"])`, configured
  with `configureEncryption(reading: <another 32-byte value>, secretKeyBase: nil)`
  and connected to the same database; it **loads** the document and
  `decrypt` throws `.notAuthentic`. Shut both apps down on every path.
- `nonStringFieldFailsToDecode` — raw-write an integer into the field;
  loading throws a decoding error (ADR decision 3's last sentence).

**`Tests/CumulusDataTests/ConditionTrapTests.swift`** —
`queryOnEncryptedFieldTraps`, as four exit tests in the file's existing
shape (`#expect(processExitsWith: .failure, observing: [\.standardErrorContent])`,
stderr asserted under `#if DEBUG` only, because a release build prints no
message — ADR 0021): `==` with a value, `== nil` on the optional field,
`.set`, and `.sort`. Add one each for `Index(\.secret)` and
`.presence(\.optionalSecret)` so open question 1's behaviour is pinned,
not accidental. Each asserts stderr contains
`"<Model>.<path> is an EncryptedString"`. An exit-test body cannot
capture, so build any needed value inside the closure with `JSONDecoder`.
Add a positive control in the same file: a KeyPath to a plain `String`
field of the same model resolves without trapping, and `readonlyFields`
naming the encrypted field does not trap. The two existing cases stay
unchanged.

**`Tests/CumulusDataTests/CompileFail/view-encrypted-string.swift`** and
one `@Test` in `CompileFailTests.swift` — a `Template` struct (shape of
`view-escaped-safehtml.swift`) importing `CumulusView` and `CumulusData`,
with a `let secret: EncryptedString` and one line
`buffer.text(secret)  // COMPILE-FAIL`. The harness uses the **first**
marker only and re-typechecks the file without that line as the positive
control, so keep exactly one marked line and make the rest compile
warning-free. Call
`expectCompileFailure(fixture: "view-encrypted-string.swift", naming: ["EncryptedString", "CustomStringConvertible"])`.
Do not mark the optional or `escaped` shapes (fact 5: different wording);
they may appear only if they are not in the control. Add the fixture to
the suite's doc comment list. The directory is already excluded in
`Package.swift`.

**`Tests/CumulusQueueTests/EncryptedFieldJobTests.swift`** —
`encryptedFieldInJob`, Mongo-gated like its neighbours, using `withQueue`
from `QueueTestSupport.swift` (its own scratch database) and
`app.cumulus.queue.performEnqueued(at:)`. A job's `perform(_ job:)` loads
a model through `job.db`, decrypts with `job.application.cumulus.secrets`,
encrypts a new value and saves; the test asserts the result from outside.
No `Request` exists anywhere in the case. The "from a command" half of the
issue's criterion is covered by the unit suite: every call there is made
with a bare `Application`'s secrets, which is all a command has; the API
takes no `Request`.

**Existing tests that must stay green with no edit:** `SecretsTests`,
`SignedMessageTests`, `SignedCookiesTests`, `DriverBoundaryTests` (the new
public surface names only `ObjectID`; `EncryptedString.swift` and
`DecryptionFailed.swift` should need no `import MongoKitten`),
`PublicTypeNameTests` (`EncryptedString` and `DecryptionFailed` are not
Foundation, Vapor or Prose model names), every `@Model` macro test (the
macro does not change). No golden changes: this is not template-compiler
work. No generator test: the CLI does not change.

## Non-Goals

- **No change to `@Model`, `CumulusDataMacros`, `Model+Write.swift` or the
  query terminals** (ADR Consequences). In particular nothing in
  `Query+Terminals.swift`: #480 owns that file right now.
- **No compile-time refusal of queries** — no `@available(*, unavailable)`
  or `deprecated` overloads. ADR decision 6 probed and rejected both.
- **No second, non-trapping path resolver** so that `presence` or
  `errors.add` works on an encrypted field (open question 1). Follow-up
  issue if the owner wants it.
- **No rotation:** no `previous:` keys, no re-encryption command, no
  `rotatedKeyStillDecrypts` test (ADR decision 7).
- **No generic `Encrypted<T>`, no `EncryptedData`, no deterministic
  mode, no BSON binary storage, no Rails ciphertext format.**
- **No transparent decryption** and no plaintext property, cache or
  memoization on the model or the value.
- **No `CustomStringConvertible`** on `EncryptedString`, and no
  `HTMLBuffer` overload for it — its absence is the feature.
- **No public test initializer** for `EncryptedString` and no helper in
  `CumulusTesting`; tests go through `Codable`.
- **No change to `cumulus new` or `cumulus g`** templates: generated apps
  do not call `configureEncryption()` (ADR decision 2).
- **No README, `deploy.yml` or compose change** — `ENCRYPTION_KEY`'s row
  and the loss note in deploy docs belong to #477.
- **No port work:** no `Webhook`, `SiteSetting` or job in prose-swift
  (#469, #473), and no encrypted model added to `Sources/CumulusFixtures`.
- **No change to `SecretsState.ready`'s shape**, to `configure()`'s
  behaviour, or to `routes(_:)`'s secrets check.
- **No logging hook** to put the model and field in the request log
  (open question 7).
- **No refactor of `SecretsError`** into two error types, and no edit to
  ADR 0073 or any other accepted ADR.
- **No new dependency** and no `Package.swift` edit.

## Risks

- **Security-adjacent code with easy-to-miss mutants.** Each binding
  (collection, field, id) needs a test where it is the *only* thing that
  differs; `ciphertextBoundToCollection` is the one most likely to be
  written vacuously (see its note). Before opening the PR, check by hand
  that dropping each component from the associated data fails exactly one
  test, and that replacing the random nonce with a fixed one fails
  `sameValueEncryptsDifferently`.
- **The trap sits on a hot, shared path.** `Condition.path(_:)` serves
  every query, update, sort, index and validation rule. The added work is
  one metatype comparison; keep it after the existing guard and add no
  allocation. A mistake here breaks every Mongo suite at once, which is
  also how it would show.
- **`EncryptedString.init` must not call `Condition.path`.** It would
  trap on its own field. Use `M.fieldPath` directly.
- **The `reason` name pair** (fact 4) is unusual. A reviewer or a
  formatter-minded implementer may "fix" it by adding a `String`
  `reason`, which does not compile, or by renaming the stored property,
  which leaves the ADR's surface. Keep it and comment why. On the
  concrete type `error.reason` is the `Reason`; through `any AbortError`
  it is the `String`.
- **Unprobed on Swift 6.2 / Linux:** the view fixture's diagnostic
  wording, `valueType` comparison, and the `reason` pair. Step 9's
  container run is not optional. If 6.2 words the view error without
  `CustomStringConvertible`, narrow `naming:` to what both toolchains
  print and say so in the PR; do not weaken it to nothing.
- **`Data(base64Encoded:)` strictness** is assumed identical on Darwin and
  Linux Foundation for the malformed cases listed; the container run
  checks it through `malformedValuesAreRejected`.
- **Message truth.** `.missing` and `.notConfigured` now serve two
  variables. A text that is specific but false (cookies for
  `ENCRYPTION_KEY`, `configure()` for `EncryptedString`) is a blocking
  review finding; `errorTexts` pins both directions.
- **Parallel sessions.** `SKILL.md` and `docs/issues/m5/README.md` are
  edited by most M5 issues. Keep the skill change to one appended
  subsection and the ledger change to one line, and rebase just before
  the PR. `CompileFailTests.swift` and `ConditionTrapTests.swift` may
  also be touched by others; additions only, at the end of each suite.
- **Exit tests and compile-fail tests run child processes**; follow the
  existing files' shape exactly (they already avoid blocking the
  cooperative pool) and add no wall-clock bounds.
- **A second production `Application` in `otherKeyFails`** must be shut
  down on the failure path, or the test process crashes at exit instead
  of reporting the failure.
- **No migration and no backfill:** no stored data exists (Prose never
  ran in production; ADR "Pulling need").

## Complexity Assessment

high — the code is small (two new source files, one new function and one
guard), but it is security-adjacent cryptography with a threat table of
roughly forty test cases across four test targets, a trap on the ODM's
shared path, and nine places where the ADR is silent and the reading must
be stated rather than guessed.

## Amendment 1 (2026-12-16): review fixes for PR #495

The PR #495 review (comment 7774455176) found no Blocking items and three
should-fix items. The owner approved all three ("Apply all", 2026-12-16).
Nothing else changes.

1. **Strict base64.** In `Sources/CumulusData/EncryptedString.swift`,
   `plaintext(model:path:id:with:)` decodes the body with
   `Data(base64Encoded:)`. Foundation also accepts encodings that are not
   canonical: an extra trailing `=`, or changed unused bits in the last
   character before the padding. Those decode to the same bytes, so an
   altered stored string still decrypts. After decoding, require
   `combined.base64EncodedString() == body`; any mismatch throws
   `.malformed`. Tests in `Tests/CumulusDataTests/EncryptedStringTests.swift`:
   two cases built from a real sealed value, one with an extra trailing
   `=` and one with the last data character's unused bits flipped (pick a
   value whose padding leaves unused bits). Both must give `.malformed`.
   They may be rows of `malformedValuesAreRejected` or a sibling test.
   The orchestrator checks them on `swift:6.2-noble` as well.
2. **A `unique` trap test.** In `Tests/CumulusDataTests/ConditionTrapTests.swift`,
   add one exit-test row: a `unique` validation on the encrypted field
   traps, naming the model and the field, in the same style as
   `presenceOnEncryptedFieldTraps`.
3. **Record the decision 3 difference in ADR 0073.** Add a section at the
   end of `docs/adr/0073-encrypted-fields.md` headed
   "Amendment (2026-12-16)". Leave the original text untouched. It
   records that MongoKitten's default `.adaptive` decoder loads an Int,
   Double or Bool stored in an `EncryptedString` field as text, so the
   document loads and `decrypt` fails with `.malformed`. A subdocument
   still fails to load. The security property is unchanged: a non-string
   value is never accepted as plaintext. It also names the test that pins
   this, `nonStringFieldFailsToDecode`.

Order: 1 (red test, then the fix), 2, 3, then `swift format lint`. Then
`swift build --build-tests` and the filtered tests, through
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_442 /Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 442 …`.
