---
name: cumulus-cookie-and-secrets-facts
description: Probed Vapor 4.122.1 / swift-crypto 4.5.2 facts for planning anything on cookies, signing, flash, CSRF tokens or boot-time secrets (#209, #210, #212) — exact Set-Cookie serialization, middleware at .beginning survives a thrown redirect, Crypto reachable through import Vapor, no base64url on Data, and the consequence that the ADR 0029 non-GET boot check reaches every write-route test
metadata:
  type: project
---

Probed 2026-12-04 (Vapor 4.122.1, swift-crypto 4.5.2, Swift 6.4.2 macOS; **not** on Linux) while
planning #209, with a throwaway `Tests/CumulusCoreTests/ZZProbe*.swift`.

- **`HTTPCookies.Value.serialize(name:)` attribute order is fixed**: `name=value; Expires=…;
  Max-Age=…; Domain=…; Path=/; Secure; HttpOnly; SameSite=Lax`. Whole `Set-Cookie` strings can be
  pinned. Observed: `__Host-flash=abc-_x.def-_y; Path=/; Secure; HttpOnly; SameSite=Lax` and a delete
  as `gone=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; Path=/; Secure; HttpOnly; SameSite=Lax`.
  The init defaults are `path: "/"`, `sameSite: .lax`, `isHTTPOnly: false`.
- **`response.cookies` is a dictionary**: several cookies serialize in random order, and assigning
  through it reparses and rewrites every `Set-Cookie`. Append with
  `response.headers.add(name: .setCookie, value:)` and look headers up by name prefix in tests.
- **Request cookies**: `Cookie: __Host-x=abc-_x.def-_y; b=a=b; q="quoted"` reads back
  `abc-_x.def-_y`, `a=b`, `quoted` (quotes stripped). base64url plus `.` is safe as a value.
- **A middleware added with `at: .beginning` sits outside `ErrorMiddleware`**: headers it adds after
  `next.respond` survive a route that throws `Abort.redirect` (303 carried all three cookies).
- **`import Vapor` is enough for `HKDF<SHA256>.deriveKey`, `HMAC<SHA256>.authenticationCode` and
  `isValidAuthenticationCode`** (`Exports.swift:4` re-exports `Crypto`); a wrong-length MAC returns
  false, no trap. **`Data` has no `base64URLEncodedString` there** — hand-roll base64url.
  32 bytes → 43 characters.
- `Environment(name: "production", arguments: ["App"]) == .production` is true (name equality).
- Vapor passwords: `req.password.async`, `app.password`, `app.passwords.use(.bcrypt(cost: 4))` exist.
- **ADR 0029's "non-GET route needs `secrets.configure()`" check breaks every existing suite that
  registers a write route** (`withAdminRoutes` in CRUDRoutesTests is shared by MethodOverride and
  FilterRedirect tests). Any plan implementing or touching that check must budget the one-line fix
  per site. `CumulusFixtures`, `cumulus new` apps and prose-swift are GET-only (as of this date).
- **An `assets`-command exemption for a boot requirement must also satisfy every later check that
  asks "was it configured"**, or the Docker build stage fails one step later (ADR 0018 pattern).
- App-developer docs live in `.claude/skills/cumulus-conventions/SKILL.md` and `///` comments; there
  is no `docs/guides`. "The docs show X" in an issue means those two places.
- `PublicTypeNameTests` scans the sources, so new public types need no test edit — but still run the
  "cannot find type" probe when naming them (a typealias per candidate in a throwaway test file under
  `swift build --build-tests` reports them in one pass; `Session` is a resolving control).
- An unfiltered `swift test` compile error prints the whole swift-frontend command line (tens of KB);
  always pipe probe runs through `grep -E "^PROBE|File.swift:[0-9]+:[0-9]+: "`.

**Why:** these decided the wire format, the header-append choice and the test shapes in the #209
plan, and the boot-check blast radius is invisible from the issue text.

**How to apply:** cite for #210 (`form_token` cookie, same middleware), #212 (generated tests assert
cookies), any later cookie or secret work. Related: [[cumulus-vapor-http-and-boot-facts]],
[[cumulus-form-decoding-facts]], [[public-type-naming-facts]], [[cumulus-fixture-and-test-facts]].

**Base64 canonical form (probed 2026-12-04, Swift 6.4 macOS and `swift:6.2-noble`, same on both):**
`Data(base64Encoded:)` ignores the unused low bits of the final character, so non-canonical text
decodes (`YR==` gives `[97]`, same as `YQ==`): 3 aliases for a 2-mod-3 byte count (a 32-byte MAC),
15 for a 1-mod-3 count, none for a multiple of 3. Any signed-text format must refuse text where
`encode(decode(text)) != text`, and its tamper tests must alter the **final** character of each
half, using values of length 1 and 2 mod 3 — a 12-byte test value cannot show the fault. A tamper
test that flips only the first character proves nothing about this. Applies to #210's form token.

**Signed-message planning facts (#301, ADR 0041, 2026-12-09):**
- `SecretsError.notConfigured`'s description did not contain `SECRET_KEY_BASE` and said "needs signed
  cookies"; any new feature throwing it must check the text is true for that feature.
- `SecretsState.ready` is pattern-matched with full binding lists in two sources and
  `FormTokenTests.swift`; adding an associated value is a compile break at each (`case .ready =` sites
  are unaffected).
- `Mutex` (Synchronization) inside a `final class: Sendable` is the house lock idiom
  (`RequestScope.Box`); `Mutex` is non-copyable so it cannot be an enum payload.
- `CumulusCoreTests` has no CumulusData dependency: a core feature exercised with `ObjectID` is
  tested in `CumulusFixturesTests` (precedent `FormObjectIDTests.swift`).
- Probed on macOS 6.4: `JSONEncoder` emitted `{"exp":…,"m":…}` for a struct declared `m, exp` (key
  order is not declaration order — never slice a signed JSON body by position); a Codable struct with
  no stored properties decodes from any JSON object; `Int64(exactly: Double(Int64.max))` is nil;
  `Duration.milliseconds(500).components.seconds == 0`.
