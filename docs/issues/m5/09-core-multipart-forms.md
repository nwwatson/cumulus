---
title: "Core: multipart form decoding and file fields (per the ADR from draft 01; closes #230)"
labels: [complexity:high, area:core, kind:feature]
depends_on: [01-design-attachments-storage-and-variants]
---
## Milestone & why now
M5. This implements the request half of the ADR from draft 01. Every
upload in Prose arrives as a `multipart/form-data` form field:
- the featured image on the post form
  (`admin/posts/_settings_fields.html.erb:108`, `form: "post_form"`);
- the avatar (`admin/profiles/edit.html.erb:23`);
- the default OG image (`admin/settings/edit.html.erb:54`);
- the email header logo (`admin/newsletter_settings/edit.html.erb:35`);
- the REST API's `file` part (`api/v1/assets_controller.rb:5-6`).

Cumulus reads URL-encoded bodies only:
- `req.form` throws `FormError.unsupportedContentType` (415) for anything
  else (`Forms/Request+Form.swift:26,51`);
- `_method` is read from URL-encoded bodies only
  (`Routing/MethodOverride.swift:33`), which is #230;
- the form token's `authenticity_token` field is too
  (`Security/FormToken.swift:41-42`), so a plain (non-Turbo) multipart
  form fails the token check;
- every POST, PATCH and PUT body is collected up to 1 MiB
  (`Routing/Cumulus+Routes.swift:48-49,57-60,109`).

prose-swift's autosave drops `File` entries and sends URL-encoded fields
for this reason (`app/javascript/controllers/autosave_controller.js:77-80`,
origin/master).

Vapor already ships MultipartKit 4.7.1 (`Package.resolved`), with
`FormDataDecoder` and a streaming `MultipartParser`. No dependency is
added. `MultipartParser` is a non-`Sendable` class, so it stays inside one
task.

First port consumer: draft 23 (the featured image on the post form,
which is also a `_method=patch` form). Drafts 22, 21, 20 and 36 follow.

## App-developer API
As the ADR from draft 01 settles it. The shape below is illustrative:
```swift
struct ProfileDraft: Decodable {
    var name: String
    var avatar: UploadedFile?   // nil when the file input was left empty
}

func update(_ req: Request) async throws -> FormOutcome {
    let draft = try req.form(ProfileDraft.self)   // URL-encoded or multipart
    if let avatar = draft.avatar {
        // avatar.filename (display only), avatar.declaredContentType, avatar.byteCount
        identity.avatar = try await req.storage.store(avatar, accepting: .images)  // draft 10
    }
    …
}

// routes: only routes that take files get the larger limit
Resource(edit: ProfilesController.edit, update: ProfilesController.update)
    .acceptingUploads(upTo: .megabytes(10))
```

## Rails analogue / deliberate divergence
`form_with` switching to multipart when a `file_field` is present,
`ActionDispatch::Http::UploadedFile` in `params`, and
`Rack::MethodOverride` reading `_method` from either form type. The
divergence is that the file field is typed on the Draft. Only a field
declared as `UploadedFile` can receive a file part, so a file can never
reach a `String` field. The body limit is declared per route, not
globally.

## Acceptance Criteria
- [ ] `req.form` reads `multipart/form-data` (any `boundary`, any
      case) under the same Draft rules as URL-encoded bodies: blank
      → `nil` for optionals, absent `Bool` → `false`, last repeated
      value wins, `\r\n` → `\n`, the same `Date`/`Decimal`/`ObjectID`
      parsing, and the same `missing`/`invalid` errors. Test
      `multipartDraftMatchesURLEncoded` runs the existing
      `FormDecodingTests` table through both encodings.
- [ ] An empty file input (`filename=""`, zero bytes) is `nil` for an
      `UploadedFile?` field and `FormError.missing` for a required one.
      Test `emptyFileInputIsNil`.
- [ ] A file part sent for a non-file field, or a text part sent for a
      file field, is `FormError.invalid(field:)`. Test
      `filePartInTextFieldIsInvalid`.
- [ ] The client's filename is kept for display only. Path separators,
      `..`, NUL and control characters cannot reach a storage key or a
      path. Test `filenameIsNotAPath`.
- [ ] A missing or empty `boundary`, a truncated body, and a part with
      no `name` are each `FormError.unreadable` (400). Wildcard content
      types are still 415. Test `malformedMultipartIs400`.
- [ ] #230: a multipart POST with `_method=patch` or `_method=delete`
      reaches `update` or `destroy`, under the URL-encoded rules (400
      for an unknown value, 404 when the action is not declared).
      `_method` is found without reading a file part into memory. Test
      `multipartMethodOverride`, which includes a file field.
- [ ] A multipart body's `authenticity_token` field passes the form
      token check. A multipart POST with neither the field nor
      `X-CSRF-Token` is 422. Tests `multipartFormTokenField` and
      `multipartWithoutTokenIs422`.
- [ ] Routes that take no uploads keep the 1 MiB limit. A larger
      multipart body to one is 413. An upload route accepts up to its
      declared limit, and one byte over is 413. Both refusals happen
      before any filter or action runs. Tests `uploadOverLimitIs413`
      and `plainRouteKeepsFormLimit`.
- [ ] The cost of an unauthenticated upload is bounded and documented:
      the body is buffered or spooled before filters run (ADR 0027
      decision 3). If the ADR spools large parts to temporary files,
      those files are removed when the request ends, including when
      the action throws. Test `uploadTempFilesRemovedAfterError`.
- [ ] `TestBrowser` can send a multipart form with fields, a file and
      the form token, and the helper is documented for app tests.
- [ ] The fixture app has one form with a file field and
      `_method=patch`, exercised end to end.
- [ ] The doc comments of `req.form` (the "Multipart waits for M5"
      line) and `formBodyLimit` describe the new rules.
- [ ] The multipart request tests pass in a `swift:6.2-noble`
      container (temporary-file paths and case-sensitive file systems),
      and the PR records this.
- [ ] #230 is closed by the PR, and its ledger box is ticked.

## Tests
Unit tests (decoding tables) and request tests through `TestBrowser`
(method override, form token, limits). No Mongo is needed.

## Out of scope
- Storing the file, content sniffing and attachments (draft 10).
- Images and variants (draft 11).
- Lexxy's direct uploads (#255).
- JSON bodies (draft 12). `req.form` still refuses `application/json`.
- `multiple` file inputs and nested `post[title]` keys. Prose has no
  form that sends them (`Message`'s attachments are unused, owner
  decision 3).
- prose-swift's autosave sending files. That is draft 23's call.
