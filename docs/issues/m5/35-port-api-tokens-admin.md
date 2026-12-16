---
title: "Port: API tokens — the `ApiToken` model and its admin page, with the raw token shown once and never stored or put in a cookie"
labels: [complexity:high, area:port, kind:feature]
depends_on: []
---
## Milestone & why now
M5, track E. The REST API (draft 36) and MCP (draft 37) authenticate
with these tokens, so they come first. prose-swift has no token model or
page. ADR 0029 fenced `flash[:raw_token]` to M5 with "a signed cookie
doesn't hide its value, so it may be the wrong place for a secret"
(`docs/adr/0029-sessions-flash-auth.md:131-134,303`).

Prose's behaviour:
- **Model** (`api_token.rb`): user, `name` (required), `token_digest`
  (unique), `token_prefix`, `last_used_at`, `last_used_ip`, `revoked_at`.
  - `generate_for` (`:12-21`): the raw token is `"prose_"` + 64 hex
    characters (`SecureRandom.hex(32)`); the record keeps
    `SHA256.hexdigest(raw)` and the first 12 characters; the raw token
    is returned once and never stored.
  - `find_by_raw_token` (`:23-28`): digest lookup among unrevoked
    tokens. `revoke!` sets `revoked_at` (soft). `touch_usage!` records
    time and IP (draft 36 calls it).
- **Admin** (`admin/api_tokens_controller.rb`, `routes.rb:140`): index,
  create, destroy.
  - Index: an admin sees every token with its owner; a writer sees only
    their own (`:3-9`). Each row shows name, `prefix...`, owner (admin
    only), last used, created and an Active or Revoked badge, with
    "Revoke" on active ones (`api_tokens/index.html.erb:35-115`).
  - Create: `current_user.generate_api_token!(name:)`, then the raw
    token goes into `flash[:raw_token]` and the index shows it in a box
    with a Copy button (`:12-14`, view `:8-18`). A blank name raises in
    `create!` (a 500); the form's `required` is the only guard.
  - Destroy revokes. An admin may revoke any token, a writer only their
    own (`:25-31`).
- Rails' default cookie store is encrypted, so Prose's flash hides the
  token from the browser. Cumulus's flash is signed only (ADR 0029
  decision 2), so the port **must not** use flash for it.

## App-developer API
App code. The reveal mechanism is this issue's decision; the
recommendation uses what exists (ADR 0063):
```swift
func create(_ req: Request) async throws -> FormOutcome {
    let form = try req.form(ApiToken.Create.self)
    let (token, raw) = try await ApiToken.generate(for: Current.user, name: form.name, on: req.db)
    // 200 Turbo Stream: the only response that ever carries `raw`.
    return .stream(.replace("token_reveal", TokenRevealed(raw: raw)),
                   .replace("api_token_list", ApiTokenList(tokens: …)),
                   orRedirect: Routes.adminApiTokens.path(),
                   alert: "Token created, but it can only be shown on a Turbo request. Revoke it and try again.")
}
```

## Rails analogue / deliberate divergence
`flash[:raw_token]` becomes a stream response (or another decision
recorded here) because Cumulus's flash cookie is readable. Options
weighed in the PR: (a) the Turbo Stream above, whose non-Turbo fallback
redirects without the token; (b) a short-lived server-side reveal
record bound to the session and deleted on first read. Encrypted fields
(drafts 05/15) exist, but they are for secrets stored on a record
(webhook signing secrets, the ActivityPub key), not for the flash, which
they do not cover (05's out of scope). A blank name answers 422 instead
of Prose's 500.

## Acceptance Criteria
- [ ] `ApiToken` has Prose's fields, a unique index on `tokenDigest`, and
      an index on `userID`. Test.
- [ ] Generated tokens are `prose_` + 64 lowercase hex from a CSPRNG
      (`SystemRandomNumberGenerator` or swift-crypto); the stored digest
      is SHA-256 hex of the whole raw token, and the prefix its first 12
      characters. No Rails tokens carry over (Prose never ran in
      production), so this is Prose's format by choice, not for
      compatibility. Test.
- [ ] `ApiToken.authenticate(raw:)` finds only unrevoked tokens by digest
      and returns nil for blank, unknown or revoked input. Lookup is by
      the digest's index, never by comparing raw tokens in Swift (the
      same reasoning as ADR 0029's timing row). Tests.
- [ ] **The raw token leaks nowhere but one response body.** After
      create, the raw value appears in exactly one HTTP response body,
      and in no `Set-Cookie` header, `Location` header, URL, log line or
      Mongo document. That response carries `Cache-Control: no-store`.
      Test: capture every header, the log and the collection, and search
      them for the raw value.
- [ ] Reloading the index after create does not show the raw token
      again. Test.
- [ ] A blank name answers 422 with the form error and creates nothing.
      Test.
- [ ] An admin sees all tokens with owners; a writer sees only their own
      and no owner column. Tests.
- [ ] A writer revoking another user's token gets 404 and the token stays
      active; an admin can revoke any. Revoking sets `revokedAt` and keeps
      the row. Tests.
- [ ] Create and revoke require the form token. Test.
- [ ] The Copy button copies from a data attribute through a Stimulus
      controller, not an inline `onclick` string. Manual check in the PR.

## Tests
prose-swift `AppTests` against a real Mongo, plus a log-capture test.

## Out of scope
- Bearer authentication on requests (draft 36 uses `authenticate`).
- Token scopes or expiry: Prose has neither.
- Hard delete of tokens.
- Writer/admin powers beyond Prose's (see draft 36 on owner decision 2).
