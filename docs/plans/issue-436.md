# Issue #436: Core: multipart form decoding and file fields (per the ADR from draft 01; closes #230)

Planned 2026-12-16 against `origin/master` e898a5e (ADRs 0069-0077 accepted).
The governing text is ADR 0069 decisions 4, 5 and 11, its "Settled by the
sibling ADRs" section, and ADR 0070 decision 10. Where the issue body and
ADR 0069 disagree, the ADR wins (the issue's own "Changes from the accepted
M5 ADRs" section says so).

## Understanding

`req.form` must read `multipart/form-data` under the URL-encoded Draft rules,
with one new field type, `UploadedFile`, that is the only thing a file part
can decode into. Multipart is accepted **only** on routes that opt in with
`.acceptingUploads(upTo:)`. Those routes register with `body: .stream`; a
wrapper reads the whole body before anything else, spooling file parts to
`storage/tmp/uploads/` and keeping text parts in memory (1 MiB cap). The form
token check and the `_method` override then read the parsed text parts, which
closes #230. Every other route is unchanged: 1 MiB collected body, multipart
is 415.

**Order on an upload route** (ADR 0069 decision 4): limit and body read (413,
400) → form token (422) → `_method` (400, 404) → param parse → filters →
action → spool files removed.

### Resolution: `multipartOnPlainRouteIs415` versus "a larger multipart body to a plain route is 413"

They do not contradict; body size decides which one is met first.

| Request to a route **without** `acceptingUploads` | Answer | Who answers |
|---|---|---|
| multipart, over 1 MiB | 413 | Vapor, while collecting, before the token check, any filter or the action (`plainRouteKeepsFormLimit`, running server only) |
| multipart, 1 MiB or less, valid `X-CSRF-Token` header, action calls `req.form` | 415 | `req.form` (`multipartOnPlainRouteIs415`) |
| multipart, 1 MiB or less, token only in the body field | 422 | the token check: a plain route never parses multipart, so the field is not read |
| multipart POST to a member path (`_method` in the body) | 404 | `_method` is not read on a plain route; today's pin in `MethodOverrideTests` stays |

So the 415 is not "before any filter": filters run and the action's
`req.form` refuses. Only the 413 is before filters. The issue criterion "both
refusals happen before any filter or action runs" applies to the two 413s
(plain route over 1 MiB, upload route over its limit).

### Facts probed for this plan (macOS, Swift 6.4, Vapor 4.122.1, MultipartKit 4.7.1; not yet on Linux)

A throwaway suite on a plain Vapor app with `body: .stream` routes, run with
`app.testing(method: .running(port: 0))` and in memory:

- `for try await chunk in req.body` works for all three body states: streamed
  (3 MB arrived in many chunks), collected (a small body with a matching
  `Content-Length` arrives **already collected** even on a `.stream` route,
  and the in-memory tester always hands a collected body), and absent (a
  bodyless POST yields no chunk, no trap).
- Throwing `Abort(.payloadTooLarge)` part-way through the stream, and throwing
  it without reading the stream at all, both answered 413 with no assertion,
  and the next request was served.
- `req.body.collect(max:)` on a `.stream` route leaves `req.body.data` set, so
  `req.form`, `req.content` and the existing token and `_method` readers work
  unchanged afterwards. With no body it returns `nil` and `data` stays `nil`.
- `MultipartParser` fed chunk by chunk inside one async function, with
  callbacks capturing a local class instance, compiles under
  warnings-as-errors and parsed a 3 MB file part to a file of the right size.
- **The parser reports nothing for a truncated body.** Cut after `--x-` of the
  closing delimiter it had already fired `onPartComplete` for the last part
  and threw nothing; cut mid-part it just stops. Its state is private. An
  empty body and a body with no boundary at all (`name=Ada`) also parse
  "successfully" with no events. `--x--\r\n` alone (a form with no fields) is
  a syntax error. LF-only line endings are a syntax error.
- A part with no `Content-Disposition`, or one with no `name`, is delivered
  like any other part: Cumulus must check.
- `HTTPMediaType.parameters["boundary"]` is **case-sensitive**: `BOUNDARY=x`
  is not found. `boundary=` and `boundary=""` both give `""`. `type`/`subType`
  keep the sender's case.
- `MultipartPart(headers:body:).name` and
  `headers.contentDisposition?.filename` (Vapor) unquote and unescape:
  `filename="..\\evil/pa\"th.png"` reads as `..\evil/pa"th.png`; `filename=""`
  reads as `""`; no `filename` reads as `nil`; `filename*=UTF-8''%e2…` comes
  back undecoded as the filename.

## Milestone

M5 (PRD §5). The pulling Prose needs are the five uploads the issue lists: the
post form's featured image (`admin/posts/_settings_fields.html.erb:108`, also
a `_method=patch` form), the avatar (`admin/profiles/edit.html.erb:23`), the
default OG image (`admin/settings/edit.html.erb:54`), the email header logo
(`admin/newsletter_settings/edit.html.erb:35`) and the API's `file` part
(`api/v1/assets_controller.rb:5-6`). First port consumer: #450 (draft 23).
#437 (storage) and #439 (JSON, held for this) build on it.

## ADR Coverage

**Covered by ADR 0069 (accepted 2026-12-15), decisions 4, 5 and 11:**
`.acceptingUploads(upTo: ByteCount)`, `UploadedFile` (`filename`,
`declaredContentType`, `byteCount`; the spool file internal), `req.form`
reading multipart, the 415/400/413/422 rules, the spool location, filename
sanitising. ADR 0070 decision 10 covers a JSON body on an upload route. ADR
0027 decisions 2-3 and ADR 0029 decision 7 are extended by 0069, not
contradicted. No dependency is added (MultipartKit comes through
`import Vapor`).

**Gaps: the ADR names these but does not spell them.** None changes the
design; each is a spelling. The plan proposes one, isolates it in a late step,
and the coordinator decides whether a short extends-record of ADR 0069 through
`/design-api` is required before that step. Do not edit ADR 0069 itself.

1. **The `TestBrowser` multipart helper** (decision 11: "gains a multipart
   submit: fields, one or more files (bytes, filename, declared type) and the
   form token … builds the body with `MultipartSerializer`"). No signature or
   usage is given, and ADR 0032 fixes that `TestBrowser` sends no requests.
   Proposed, in the shape of `headers`/`turboStreamHeaders`:

   ```swift
   extension TestBrowser {
       public struct Upload: Sendable {          // nested: no new top-level name (ADR 0023)
           public init(filename: String, contentType: String?, bytes: [UInt8])
       }
       /// Cookies, `Content-Type: multipart/form-data; boundary=…` and the body a
       /// browser with JavaScript off would send: `fields`, then `files`, plus
       /// `authenticity_token` when a token is known. No `X-CSRF-Token` header.
       public func multipart(
           fields: KeyValuePairs<String, String> = [:],
           files: KeyValuePairs<String, Upload> = [:]
       ) -> (headers: HTTPHeaders, body: ByteBuffer)
   }
   ```

   `KeyValuePairs` keeps order and allows a repeated name (the hidden `0` then
   the checkbox `1`). The token travels in the body so the field path is what
   app tests exercise; a test that wants Turbo's header adds
   `browser.headers` itself.
2. **`RouteEntry`'s limit field and how `cumulus routes` prints it** (decision
   4: "a new `RouteEntry` field"; ADR 0070: "whichever lands second shares its
   `RouteEntry` limit field"). Proposed: `public let uploadLimit: Int?` (bytes;
   `nil` for a route without `acceptingUploads`), and the filters cell gains
   `uploads: 10mb` after any `formToken: .skip` (`mb`/`kb` when the value is a
   whole multiple of 1,048,576 / 1,024, else the byte count). #439 adds its
   own mark for `acceptingBody`; a shared field name is its call.
3. **Which route values get `acceptingUploads`.** Decision 4 says "`Resources`,
   `Resource`, `PostRoute` and member routes (ADR 0057)". Planned against the
   narrow reading: those three and `Member`. `NestedResources`,
   `NestedResource` and `NestedMember` are not given it (no Prose upload is
   nested); see Non-Goals.

**Internal choices the ADR leaves open (no API, recorded so the PR body can
state them):** a cap of 1,000 parts per body (Risks); a body whose only
content is the closing delimiter, or that has an epilogue after it, is 400;
`UploadedFile.init(from:)` called by any decoder other than the form decoder
throws.

## Files to Touch

Source, CumulusCore:

- `Sources/CumulusCore/Forms/UploadedFile.swift` (new): the public struct of
  decision 5, its `package` spool path (for #437's `store`), a public
  `init(from:)` that always throws `DecodingError.dataCorrupted` (the form
  decoder builds the value directly), and `static func displayName(_:)`, the
  filename rule: drop everything up to the last `/` or `\`, remove NUL and
  control scalars (C0, DEL, C1), truncate to 255 UTF-8 bytes on a scalar
  boundary, empty → `upload`. Scan scalars or bytes, not `Character`s.
- `Sources/CumulusCore/Forms/MultipartBody.swift` (new): the parsed body
  (ordered text parts, file parts by name, the spool paths it created) and
  the reader that turns an `AsyncSequence` of `ByteBuffer` into one, wrapping
  `MultipartParser` inside one task. Also the `Request` storage key and
  `req.multipartBody`.
- `Sources/CumulusCore/Forms/Request+Form.swift`: multipart branch in
  `req.form`; `hasMultipartForm` and a case-insensitive `multipartBoundary`
  beside `hasURLEncodedForm`; the doc comment ("Multipart waits for M5" and
  the "1 MB" paragraph) rewritten to the new rules.
- `Sources/CumulusCore/Forms/FormDecoder.swift`: `decode(_:fromURLEncoded:)`
  gains a `files:` argument (default empty, so `RenderedForm.decode` is
  untouched); the `Keyed` container special-cases `UploadedFile` and refuses
  a file part for any other type; a `package` entry that takes a
  `MultipartBody`.
- `Sources/CumulusCore/Forms/FormError.swift`: doc comments, and the
  `unsupportedContentType` reason (it says "must be
  application/x-www-form-urlencoded", which becomes false).
- `Sources/CumulusCore/Routing/UploadRoute.swift` (new): the wrapper
  (`UploadBody.reading(limit:spoolDirectory:then:)`): `Content-Length` check,
  multipart read or 1 MiB collect, run the guarded handler, remove spool
  files on return and on throw. New file so `Cumulus+Routes.swift` gets a
  small diff (#439 edits it next).
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift`: pick `.stream` plus the
  wrapper for a route with an upload limit; pass the limit to `RouteEntry`;
  doc comments of `routes(_:)` and `formBodyLimit`.
- `Sources/CumulusCore/Routing/RouteDefinition.swift`: `PendingRoute.uploadLimit: Int?`.
- `Sources/CumulusCore/Routing/Resources.swift`, `Resource.swift`,
  `PostRoute.swift`, `Member.swift`: a stored `uploadLimit`,
  `public func acceptingUploads(upTo: ByteCount) -> Self`, set on the POST,
  PATCH and PUT routes in `collect` (the hidden `_method` POST included; not
  GET, not DELETE); type doc comments ("a POST whose URL-encoded body has
  `_method`" → form body).
- `Sources/CumulusCore/Routing/RouteEntry.swift`: `uploadLimit`, in
  `hash(into:)` too.
- `Sources/CumulusCore/Routing/RouteTableCommand.swift`: the `uploads:` mark
  and the help/doc text.
- `Sources/CumulusCore/Routing/MethodOverride.swift`: `choice(for:)` reads
  `_method` from `req.multipartBody`'s text parts; doc comment.
- `Sources/CumulusCore/Security/FormToken.swift`: `submitted(by:)` reads
  `authenticity_token` from `req.multipartBody`'s text parts; doc comments.
- One `package` setting for the spool directory on `Application.Cumulus`
  (put it in `UploadRoute.swift`): default
  `app.directory.workingDirectory + "storage/tmp/uploads/"`. #437's
  `attachments.configure(root:)` will repoint it; tests and the fixture point
  it at a temp directory. Not public.

Source, other targets:

- `Sources/CumulusTesting/TestBrowser.swift`: the multipart helper (ADR
  Coverage gap 1) and a doc-comment example for app tests.
- `Sources/CumulusFixtures/Routes.swift`: `static let profile = Resource("profile", edit:, update:).acceptingUploads(upTo: "2mb")`
  in the `StartFormToken` group.
- `Sources/CumulusFixtures/Controllers/ProfilesController.swift` (new): `edit`
  returns the concrete `Rendered<ProfilesEdit>`; `update` decodes a Draft
  (`name: String`, `avatar: UploadedFile?`) and redirects to the edit page
  with a notice naming the name, the file's `filename` and `byteCount` (or
  "no file"). No model, no Mongo.
- `Sources/CumulusFixtures/views/profiles/edit.html` (new): a whole document
  with `{ context.csrfMetaTags }`, the flash notice, and a
  `method="post" enctype="multipart/form-data"` form with
  `{ context.csrfTokenField }`, `_method=patch`, a text input and
  `<input type="file" name="avatar">`.
- `Sources/CumulusFixtures/CumulusFixtures.swift`: set the spool directory to
  a fresh directory under the system temp dir before `routes(_:)`.
- `Sources/CumulusFixtures/README.md`: inventory (third route group entry,
  fourth controller, third page, the eight-row table).

Tests:

- `Tests/CumulusCoreTests/MultipartDecodingTests.swift` (new),
  `Tests/CumulusCoreTests/MultipartRequestTests.swift` (new),
  `Tests/CumulusCoreTests/MultipartTestSupport.swift` (new: body builders, a
  temp spool directory helper).
- `Tests/CumulusCoreTests/FormDecodingTests.swift`: the pinned 415 reason;
  expose the case table to the new suite if it is not already reachable.
- `Tests/CumulusCoreTests/MethodOverrideTests.swift`,
  `FormTokenTests.swift`, `FormRequestTests.swift`: rename or re-comment the
  existing multipart rows as "on a plain route" (their expectations do not
  change).
- `Tests/CumulusCoreTests/RouteTableCommandTests.swift`: the `RouteEntry`
  helper's new argument; rows for the `uploads:` mark.
- `Tests/CumulusCoreTests/TestBrowserTests.swift`: the helper's bytes.
- `Tests/CumulusFixturesTests/FixtureAppTests.swift`: the route table pin
  (five rows → eight) and path helpers.
- `Tests/CumulusFixturesTests/ProfileUploadRequestTests.swift` (new): the
  end-to-end form.
- `Tests/CumulusDataTests/PublicTypeNameTests.swift`: only if its scanner
  counts the nested `TestBrowser.Upload` (it pins CumulusTesting's public
  types as a literal list in two places); run it and see.

Docs (shared files, edits kept minimal and append-only; other sessions edit
them too):

- `.claude/skills/cumulus-conventions/SKILL.md`: one short paragraph under
  "Controllers and routing" (`acceptingUploads`, `UploadedFile` on a Draft,
  multipart is 415 elsewhere, the `TestBrowser` helper). The "Attachments"
  section is #437's.
- `docs/issues/m5/README.md`: tick `#436` and `#230` (lines 447-448).

**Not touched:** `Package.swift`, `Package.resolved`,
`Sources/cumulus/AppTemplate/**` (so the generator run is not required),
`Sources/CumulusTesting/RenderedForm.swift`, any ADR file,
`NestedResources.swift`/`NestedResource.swift`/`NestedMember.swift`,
`Group.swift`.

## Order of Operations

0. `git fetch origin && git rebase origin/master`. Confirm no `acceptingUploads`,
   `UploadedFile` or `MultipartBody` exists yet (`grep -rn` in `Sources`).
   Coordinator: settle ADR Coverage gaps 1-3 (accept the proposals or run
   `/design-api`); steps 1-6 do not depend on gap 1.
1. **`UploadedFile` and the filename rule.** Unit tests for `displayName`
   first (`filenameIsNotAPath`). Verifiable alone.
2. **The reader** (`MultipartBody.swift`), driven by unit tests that feed
   chunks, no `Request`:
   - Input: chunks, a boundary, a byte limit, a spool directory. Output: a
     `MultipartBody`, or a thrown `Abort(.payloadTooLarge)` /
     `FormError.unreadable`. On any throw it removes the files it created.
   - Refuse an empty boundary before `MultipartParser` exists (its `init`
     preconditions).
   - The parser's callbacks are synchronous and it is not `Sendable`: keep it
     and a local state object in the one function. Callbacks only record what
     happened in this chunk (headers, body slices, part complete); after
     `parser.execute(chunk)` returns, the function applies them, so file
     writes can be awaited and at most one chunk is held. Write with
     `app.fileio` (NIO `NonBlockingFileIO`) if its async API fits; plain
     `FileHandle` writes are an acceptable fallback (the handler runs on the
     cooperative pool, not an event loop). Say which in the PR.
   - A part is a **file part** when its `Content-Disposition` has a `filename`
     parameter, empty or not; otherwise a text part. Read `name` and
     `filename` with Vapor's `HTTPHeaders.contentDisposition`. A part with no
     `Content-Disposition` or no `name` is `.unreadable`.
   - File part: the spool file is created on its first body byte (exclusive
     create, mode 0600, a random 32-hex name, directory made with
     intermediate directories). `filename=""` with zero bytes is recorded as
     "empty file input" and makes no file. Zero bytes with a filename is a
     real, empty file.
   - Text parts: bytes kept in memory; the sum of all text names and values
     over 1 MiB (`formBodyLimit`) is 413. Not valid UTF-8 is `.unreadable`.
   - Total bytes over the limit is 413 at the first byte over (exactly the
     limit is accepted). More than 1,000 parts is `.unreadable`.
   - **Truncation check** (the parser has none): keep a rolling tail of the
     bytes fed. At the end of the stream require all of: the last callback
     was a part completion with no header or body since; and the stream,
     with one optional trailing CRLF removed, ends with `--<boundary>--`.
     Otherwise `.unreadable`. This also refuses an empty body, a body with no
     boundary, and an epilogue.
   - Any error the parser throws is `.unreadable`.
3. **`FormDecoder`.** Text parts are re-encoded as one URL-encoded string
   (percent-encode every byte of each name and value except RFC 3986
   unreserved characters) and decoded by the existing path, so every Draft
   rule is the same code. Files travel beside it:
   - `Keyed.contains` is true for a file key; `decodeNil(forKey:)` is true
     for an "empty file input" key and false for a real file.
   - `Keyed.decode` with `T == UploadedFile`: a real file → the value; an
     empty input or no part → `valueNotFound`/`keyNotFound` (→ `.missing`); a
     text value under that name → `typeMismatch` (→ `.invalid`).
   - `Keyed.decode` with any other `T` and a file part under that name (real,
     or empty for a non-optional field) → `typeMismatch` (→ `.invalid`).
   - A name sent as both a text part and a file part is `.invalid`. A
     repeated file name keeps the last (all spool files are still removed).
   - A URL-encoded body decodes a Draft with `UploadedFile?` to `nil`, a
     required one to `.missing`.
   Verifiable with `multipartDraftMatchesURLEncoded`, `emptyFileInputIsNil`,
   `filePartInTextFieldIsInvalid`.
4. **Route values and the table.** `PendingRoute.uploadLimit`,
   `acceptingUploads(upTo:)` on the four values, `RouteEntry.uploadLimit`, the
   `uploads:` mark. Verifiable with `routeTable` and `RouteTableFormat` tests,
   before any body handling changes.
5. **The wrapper and registration.** In `routes(_:)`, a route with a limit
   registers `body: .stream` and
   `UploadBody.reading(limit:…, then: checksFormToken ? FormToken.guarding(route.handler) : route.handler)`.
   The wrapper, in order:
   1. `Content-Length` parses to more than the limit → 413, body unread.
   2. Exactly `multipart/form-data` (type and subtype compared without case,
      no wildcard): boundary looked up without case; missing or empty →
      `FormError.unreadable`. Else read `req.body` with the reader and store
      the result in `req.storage`.
   3. Any other content type (URL-encoded, JSON, none): `req.body.collect(max:)`
      with the same value plain routes pass
      (`max(formBodyLimit, defaultMaxBodySize)`), lowered to the route's
      limit if that is smaller. The body is then on the request as on any
      route (ADR 0070: JSON is collected like URL-encoded).
   4. Run the handler; remove the spool files when it returns **or throws**,
      and when step 2 itself throws (a client that disconnects mid-upload
      surfaces as a thrown error from the body sequence).
   Routes without a limit are registered exactly as today.
6. **`req.form`, `FormToken.submitted`, `MethodOverride.choice`** read
   `req.multipartBody` when present (last text value wins; a file part named
   `_method` or `authenticity_token` counts as `.unknown` / no field). With
   no parsed body they behave exactly as today, which is what keeps multipart
   at 415 / unread on plain routes. Update the doc comments and the 415
   reason: "Form requests must be application/x-www-form-urlencoded, or
   multipart/form-data on a route that accepts uploads."
7. **Request tests** (Test Strategy), then the existing-suite renames.
8. **`TestBrowser.multipart`** and its tests; switch the new request tests'
   hand-built bodies to it where a well-formed body is wanted.
9. **Fixture app**: route, controller, page, temp spool directory, README,
   `FixtureAppTests` pins, the end-to-end test.
10. **Docs**: SKILL.md paragraph; ledger ticks for #436 and #230.
11. **Gates.** `bin/check` (the gate; state the result in the PR). Then the
    Linux run: copy the tree to a `swift:6.2-noble` container's native
    filesystem (`COPYFILE_DISABLE=1 tar --exclude .build -cf - . | docker run --rm -i --name issue-436 swift:6.2-noble bash -c 'mkdir /w && cd /w && tar -xf - && find . -name "._*" -delete && timeout 2400 swift test --filter "MultipartDecodingTests|MultipartRequestTests|ProfileUploadRequestTests|TestBrowserTests|FormRequestTests|MethodOverrideTests|FormTokenTests"'`),
    and record the command and its pass counts in the PR body. A printed
    `Internal Error: dataCorrupted … "Corrupted JSON"` line is harmless (ADR
    0017). The generator run is not needed: `Sources/cumulus` is untouched.
12. **PR**: body says `Closes #436` and `Closes #230` (#230 is already marked
    closed on GitHub; reference it anyway), M5, the `bin/check` result, the
    container transcript summary, the 413-versus-415 table above, the
    documented cost of an unauthenticated upload, and the internal choices
    from ADR Coverage.

## Test Strategy

Swift Testing, no Mongo, no mocks. `--filter` takes the suite's type name.

`MultipartDecodingTests` (unit, `@testable import CumulusCore`; chunks in, a
temp spool directory per test, removed at the end):

- `multipartDraftMatchesURLEncoded`: every row of `FormDecodingTests.cases`
  converted to multipart parts (split on `&`, `=`; percent-decode; `+` is a
  space) and read through the reader and decoder; same value or same
  `FormError`. Rows that have no multipart form are skipped by an explicit,
  commented list, not a silent filter: the bad percent escapes (`%zz` in a
  value or a key), the bare `&featured` flag, and the 200-deep bracket key.
  Assert the skipped count so a new row cannot vanish. Plus a CRLF row
  compared on `utf8`.
- `emptyFileInputIsNil`: `filename=""` and zero bytes → `nil` for
  `UploadedFile?`, `.missing(field:)` for a required one; no part at all →
  the same; no spool file is made.
- `filePartInTextFieldIsInvalid`: a file part for `String`, `String?`, `Int`,
  `Bool`; a text part for `UploadedFile` and `UploadedFile?`; a name sent as
  both. Each `.invalid(field:)`. Include `role` sent as a file to a Draft
  without `role` (ignored, and its spool file is still removed).
- `filenameIsNotAPath`: table over `../../etc/passwd`, `..\..\x.png`,
  `C:\a\b.png`, `a/b/`, `..`, a NUL, `\r\n`, C1 controls, a 300-byte name, a
  multi-byte name cut at 255, empty → `upload`; assert no result contains
  `/`, `\`, NUL or a control scalar, and that the spool path never contains
  any part of the filename.
- `everySplitPointGivesTheSameBody` (extra): one body with two text parts and
  a file part, fed as two chunks split at every byte offset, and one byte at
  a time; identical result. This is the guard on the rolling-tail check and
  on chunk-boundary bugs.
- Reader limits: exactly the limit passes and one byte over is 413 with the
  directory empty; text parts over 1 MiB are 413; the 1,001st part is
  `.unreadable`.

`MultipartRequestTests` (request tests on `withAdminRoutes`-style tables with
a `RouteLog`, token from `formTokenBrowser`; write actions return
`FormOutcome`, GET actions a concrete type, never `some` over a file-private
type: Swift 6.2.4 can hang on that):

- `malformedMultipartIs400`: on an upload route, each a 400 with
  `FormError.unreadable.reason` and an empty log: no `boundary`, `boundary=`,
  `boundary=""`, body cut mid-file, cut after the last part's data, cut at
  `--x` and at `--x-` of the closing delimiter, a part with no `name`, a part
  with no `Content-Disposition`, LF-only line endings, an empty body,
  `name=Ada` as the body. `multipart/*` and `*/*` are 415 from `req.form`.
  One row on a running server with no body at all.
- `multipartMethodOverride`: POST with a file part and `_method=patch` →
  `update`; `delete` → `destroy`; `bogus` → 400; `delete` where `destroy` is
  not declared → 404; `_method` placed **after** the file part. In the action
  assert `req.body.data == nil` on the running-server row (the file was not
  collected).
- `multipartFormTokenField`: token only in the body field (no header) → 303.
- `multipartWithoutTokenIs422`: neither → the fixed 422 page, empty log, and
  the spool directory is empty afterwards.
- `uploadOverLimitIs413`: running server; a route with a small limit; a body
  of exactly the limit → 303; one byte over → 413 with an empty log and an
  empty spool directory; a `Content-Length` over the limit → 413. Also run
  the over-limit row in memory (the wrapper counts for itself, unlike
  Vapor's collect), and send one more request afterwards to show the server
  still answers.
- `plainRouteKeepsFormLimit`: running server (the in-memory tester never
  enforces Vapor's limit: a test of this on `app.testing()` cannot fail); a
  1.1 MB multipart body to a route without `acceptingUploads` → 413, empty
  log. A sibling upload route in the same table takes the same body.
- `multipartOnPlainRouteIs415`: small multipart body, valid `X-CSRF-Token` →
  415 with the new reason, log shows the action ran; the same body with the
  token only in the field → 422.
- `uploadSpoolsFilesNotMemory`: running server, a 3 MB file part; in the
  action: `req.body.data == nil`, the spool file exists inside the configured
  directory with size equal to `byteCount`, and its name shares nothing with
  the filename.
- `uploadTempFilesRemovedAfterError`: the action decodes the form, records
  that the spool file exists, then throws → 500 and the directory is empty;
  also empty after a normal 303.
- `jsonOnUploadRouteIsCollected` (ADR 0070): a small JSON body on an upload
  route reaches the action with `req.body.data` set and `req.form` answers
  415; over 1 MiB is 413 on a running server. A URL-encoded body on an upload
  route decodes as on any route.

`RouteTableCommandTests`: an upload route's row ends with `uploads: 10mb`;
with `formToken: .skip` both marks appear; GET and DELETE rows of the same
resource carry none. `TestBrowserTests`: the helper's headers (cookie,
content type with boundary, no `X-CSRF-Token`) and that its body, read back
through the reader, gives the fields, the token field and the file bytes.

`ProfileUploadRequestTests` (CumulusFixturesTests, no Mongo gate needed): GET
`/profile/edit`, absorb, `browser.multipart(fields: ["_method": "patch", "name": "Ada"], files: ["avatar": …])`
POSTed to `/profile` → 303; following GET shows the notice with the filename
and byte count; the same with no file; the fixture's spool directory is empty
afterwards.

**Existing pins that change, and why none is a regression:**

- `FormErrorTests` reason for `unsupportedContentType`: the old sentence is no
  longer true.
- `FixtureAppTests.theRouteTableIsTheFixturesFiveRoutes`: eight rows (the
  fixture gained `GET /profile/edit`, `PATCH` and `PUT /profile`); rename it.
- `RouteTableCommandTests`' `RouteEntry` helper: one more argument.
- The multipart rows in `FormRequestTests.otherContentTypesAre415`,
  `MethodOverrideTests.cases` and `FormTokenTests.fieldIsRead` keep their
  expectations; only names/comments change to say "plain route" / "a request
  no upload route has parsed".
- `RenderedFormTests` still refuses `enctype="multipart/form-data"` and
  `<input type="file">`: unchanged on purpose.

## Non-Goals

- Storing a file, sniffing, `req.attachments`, `Attachment`, variants, the
  boot handler that sweeps `tmp/uploads/` after a crash and checks the root
  is writable, the "Attachments" skill section, the app template's
  `.gitignore`/Dockerfile/compose changes: all #437/#438. This PR only
  removes the files a request made when that request ends.
- `.acceptingBody(upTo:)`, `req.json`, `TestBrowser.jsonHeaders`, any
  `Group(errors:)` work: #439. Do not restructure `Cumulus+Routes.swift`
  beyond the one branch; #439 edits it next.
- `acceptingUploads` on `NestedResources`, `NestedResource`, `NestedMember`,
  or as a `Group` parameter. No Prose upload needs it; file a follow-up if a
  port issue does.
- `multiple` file inputs, `[UploadedFile]`, nested `post[title]` keys in
  multipart (do not test or promise what a bracketed multipart name does).
- Teaching `RenderedForm` to read multipart forms or file inputs.
- Decoding `filename*=` (RFC 5987), charset handling per part, `_charset_`.
- Using `FormDataDecoder`, or `req.content.decode(…, as: .formData)`,
  anywhere, tests included (the reader is the only parser; tests may build
  bodies by hand or with `MultipartSerializer`).
- Reading the token or `_method` early to refuse before the body is read
  (rejected in ADR 0069 decision 4).
- A public spool-directory setting, a public `UploadedFile` initializer or a
  way to read a file's bytes from app code.
- prose-swift changes (autosave sending files is #450's call), Lexxy direct
  uploads (#255).
- Editing ADR 0069/0070/0027/0029 (accepted ADRs are not edited; pointer
  notes are #428's PR's business).

## Risks

- **Linux is unprobed.** Everything under "Facts probed" was seen on macOS
  only. The ones that matter in the container: abandoning an unread or
  half-read `.stream` body with a 413/400 (Vapor asserts "BodyStream
  deinitialized before closing" in debug builds if a stream is dropped
  open; it did not fire on macOS), a bodyless POST on a `.stream` route, and
  temp-directory paths. If the abandoned-stream case misbehaves, drain and
  discard the rest of the body before answering (what Vapor's own
  `collect` does) and say so in the PR.
- **Small bodies arrive collected even on `.stream` routes**, and always in
  the in-memory tester. The wrapper must go through `req.body`'s sequence for
  all three states and never branch on `req.body.data`. Consequence for
  tests: only a running server proves "not in memory" and Vapor's own 1 MiB
  limit; make one running tester per test (a second logs "Cannot modify
  server configuration").
- **The truncation rule is Cumulus's own**, because `MultipartParser` exposes
  no state. It is stricter than RFC 2046 (no epilogue; a form with no parts
  at all is 400). Browsers send neither. `everySplitPointGivesTheSameBody`
  is what keeps the rolling tail honest.
- **Many tiny file parts.** Within a 10 MiB limit a hostile body could name
  on the order of 100,000 file parts, one spool file each. The 1,000-part cap
  is the bound; it is an internal constant the ADR does not mention, so the
  PR must state it. Part headers are buffered by the parser itself, bounded
  only by the route's limit.
- **The documented cost of an unauthenticated upload** (criterion): up to the
  route's limit in disk writes per request, removed when the request ends;
  peak memory is the text parts (1 MiB) plus one chunk; the body is read
  before the token check and the filters. Write this in the
  `acceptingUploads` and `formBodyLimit` doc comments.
- **Tests run with the package root as the working directory**, so the
  default spool path would create `storage/` in the repo. Every test table
  and the fixture must set the `package` spool directory to a temp
  directory; check `git status` is clean after `bin/check`.
- **Errors move earlier on upload routes.** A malformed multipart body
  without a token is 400 there (body read first), where a malformed
  URL-encoded body without a token is 422. That follows ADR 0069's order;
  note it in the PR.
- **`HTTPMediaType ==`** ignores parameters and treats `*` as a wildcard:
  compare type and subtype by hand, as `hasURLEncodedForm` does, and look up
  `boundary` without case.
- **Scan bytes or scalars, not `Character`s**, in the filename rule and any
  header handling (`"\r\n"` is one `Character`; a combining mark hides the
  byte before it).
- **Swift 6.2.4 compile hang** on a `some`-returning action of a
  file-private controller passed to an `any` route parameter: keep new test
  and fixture actions on concrete return types and give the container run a
  timeout.
- **`NonBlockingFileIO`'s async API** was not probed; `FileHandle` is the
  stated fallback.
- **Concurrent sessions** touch `SKILL.md`, `docs/issues/m5/README.md` and
  possibly `PublicTypeNameTests.swift`; keep those edits to single
  paragraphs/lines and rebase before the PR. #439 is held on this PR's
  changes to `Cumulus+Routes.swift`, `RouteDefinition.swift` and
  `RouteEntry.swift`.
- **Size.** If the PR grows past review size, the clean cut is steps 1-7
  (framework) then 8-10 (helper, fixture, docs) as a stacked second PR; the
  issue's criteria need both before it closes.

## Complexity Assessment

high — a hand-rolled streaming reader over a parser that reports neither
truncation nor chunk boundaries, a new body path in route registration that
three readers (form, token, `_method`) must agree on, security bounds that
only a running server and a Linux container can prove, and pins in five
existing suites.

## Amendment 1 (2026-12-16): part-header cap, from the review of PR #490

The review found one Blocking defect: part headers are an uncounted in-memory channel. MultipartKit's `MultipartParser` collects a header name and value in an unbounded `[UInt8]` until the line ends. The reader counted those bytes only against the route limit. A file part's `name` was also not counted against the text cap. So on a 10 MB upload route, an unauthenticated request could hold about 10 MB of header in memory, several times over, which ADR 0069 decision 4 rejects. The owner approved this fix ("Apply all", relayed from the M5 session).

Changes, all in `Sources/CumulusCore/Forms/MultipartBody.swift` plus its tests and doc comments:
1. **Cap the header bytes of each part at 16 KiB.** This is a fixed internal constant, not configurable; a browser's part header is under 300 bytes.
   - The parser's state is private, so the reader counts the bytes it has fed in since the current part began (the start of the body, or the previous part's completion) until a body or completion event shows the headers are done (corrected in Amendment 2).
   - Feed the chunk in slices if needed, so the refusal comes as soon as the cap is passed, before the rest of the body is read.
   - Past the cap, throw `FormError.unreadable` (400) and remove any spool files, as on other malformed bodies.
2. **Count a file part's field name against the same 16 KiB header bound.** A long `name="…"` is refused even when the part has a `filename`.
3. **Make the documented memory bound true.** Update the "1 MiB plus one chunk" sentences: MultipartBody.swift:119, PostRoute.swift:104, Member.swift:85, Resource.swift:104, Resources.swift:147, Cumulus+Routes.swift:125-126. They should state the bound the code now enforces: 1 MiB of text parts, plus 16 KiB of headers for each part, at most 1,000 parts, plus what Vapor buffers. Vapor's async body sequence buffers up to its high-water mark of 20 chunks, not one. Keep the sentences short and identical in each place.
4. **Tests,** one row each for the reviewer's three probes on an upload route, each refused with 400 before the body ends, with the spool left empty:
   - a file part with a header value longer than 16 KiB (`X-Pad:`);
   - a file part whose `name="…"` is longer than 16 KiB;
   - a text part with a header longer than 16 KiB.

   Add a fourth row for a header name that never ends. Add a row proving a header just under 16 KiB is accepted. These go into `MultipartDecodingTests`, at the reader level, and `MultipartRequestTests`, with at least one row on a running server.

Out of this amendment: the review's "should fix" items and nits are filed as #502 (ledger box added in this PR).

## Amendment 2 (2026-12-16): count retained file-part metadata, from review 2 of PR #490

Review 2 (https://github.com/nwwatson/cumulus/pull/490#issuecomment-7781898271) found that the 16 KiB cap is per part. A completed file part keeps its field name (as a `files` key), its declared `Content-Type` and its display filename for the whole request, and none of these were counted. So 644 file parts with 16 KB names held 10.4 MB on a 10 MiB route without writing to disk. The owner approved the fix ("Amend and rebuild").

Changes:
1. When a file part completes, count the UTF-8 bytes it keeps (its field name, declared content type and display filename) against the same 1 MiB budget as text parts, through `addText` or the same counter. An empty file input counts too. Past the budget, refuse with 413, the same as the text cap, and remove the spool files. Memory kept for the request is then at most 1 MiB in total. The 16 KiB cap bounds only the headers of the part being read.
2. Reword the memory-bound sentence identically in the six doc sites: `formBodyLimit` in Cumulus+Routes.swift, `acceptingUploads` on PostRoute, Member, Resource and Resources, and MultipartBody.swift. The new sentence: "In memory it costs at most 1 MiB of text parts and file-part names and types, plus 16 KiB for the headers of the part being read, plus Vapor's buffered chunks (high-water mark 20)."
3. Tests:
   - the 644-part body (unique 16,200-byte names, `filename=""`) is refused, with the spool empty;
   - the 645-part body (short names, 16,150-byte `Content-Type`) is refused, with the spool empty;
   - an exact-cap row for a part that follows a file part, with the delimiter split across two chunks (inside the delimiter, and just after it). Review 2's should-fix 1.
4. Fix the Amendment 1 nit in this file: the header count stops at a body or completion event, not at "the first header … event".

## Amendment 3 (2026-12-16): coalesce body events, from review 3 of PR #490

Review 3 (https://github.com/nwwatson/cumulus/pull/490#issuecomment-7782696345) found that MultipartKit emits one `onBody` event, with a newly allocated one-byte `ByteBuffer`, for each `\r` in file data that isn't part of a delimiter. The reader logs every event of a slice before applying any, and `removeAll(keepingCapacity: true)` keeps the log's grown capacity. So a stalled request whose file starts with 64 KiB of 0x0D held about 3.1 MB, peaking at about 11.5 MB, outside the documented "at most" bound. The owner chose the code fix ("Coalesce and rebuild").

Changes, in Sources/CumulusCore/Forms/MultipartBody.swift and its tests:
1. **Coalesce consecutive body events.** In the `onBody` callback, when the log's last event is a body event, append the new bytes to that event's buffer instead of adding a new event. The log then holds at most about one slice's bytes plus a few events. Consecutive body bytes of one part reach the spool in one write per slice; this is #502's "coalesced writes" item, so tick that item on #502.
2. **Don't keep the log's capacity.** After a slice whose log grew past a small bound, release it, for example with `removeAll()` without keeping capacity, or by replacing the array. Choose whichever is simplest once step 1 holds the log to a few events.
3. **Make the bound exact in the six doc sites:** `formBodyLimit` in Cumulus+Routes.swift; `acceptingUploads` on PostRoute, Member, Resource and Resources; and `MultipartBody.read`. Change "16 KiB for the headers" to "16 KiB of header bytes for the part being read" (review 3 should-fix 3). Keep the sentence identical in all six places. Add nothing else to it unless the measured bound requires it, and if it does, say so in the report.
4. **Tests:**
   - Reader-level: a file part whose body is 64 KiB of 0x0D, fed as one chunk, is spooled byte-exact. The parser's event log holds a small number of events for that slice: assert a count bound, through an internal test seam if needed.
   - A file of mixed `\r`, `\r\n` and near-miss delimiters (`\r\n-`, `\r\n--`, `\r\n--x` with a wrong next byte) is spooled byte-exact across several chunkings. This guards the coalescing against corrupting data.
   - Review 3 should-fix 1: a third row in `filePartMetadataOverOneMiBIs413`, with 644 parts, `filename="a.png"` and 16,200-byte unique names, refused with 413 and an empty spool.
   - Review 3 should-fix 2: an exact-edge row. File parts whose counted bytes total exactly 1,048,576 are read; one more byte of name gives 413.
