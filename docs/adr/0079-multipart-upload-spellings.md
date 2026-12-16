# 0079 — Multipart upload spellings: `TestBrowser.multipart(fields:files:)`, `RouteEntry.uploadLimit`, `acceptingUploads` on four route values

**Status:** accepted · 2026-12-16 · extends 0069 decisions 4 and 11
(and 0032 decision 1 for `TestBrowser`)

Issue #436 (draft 01, closes #230). ADR 0069 settles the design of
multipart uploads but names three things without spelling them. The plan
for #436 (`docs/plans/issue-436.md`, "ADR Coverage", gaps 1-3) proposed a
spelling for each; the owner accepted all three on 2026-12-16. None changes
the design of 0069; each is a name.

## Decisions

### 1. `TestBrowser.multipart(fields:files:)` returns headers and a body

ADR 0069 decision 11 says `TestBrowser` "gains a multipart submit: fields,
one or more files (bytes, filename, declared type) and the form token …
builds the body with `MultipartSerializer`". ADR 0032 decision 1 fixes that
`TestBrowser` sends no requests, so the helper builds what a request needs
and the test sends it, in the shape of `headers` and `turboStreamHeaders`:

```swift
extension TestBrowser {
    public struct Upload: Sendable {
        public init(filename: String, contentType: String?, bytes: [UInt8])
    }

    public func multipart(
        fields: KeyValuePairs<String, String> = [:],
        files: KeyValuePairs<String, Upload> = [:]
    ) -> (headers: HTTPHeaders, body: ByteBuffer)
}
```

```swift
let upload = browser.multipart(
    fields: ["_method": "patch", "name": "Ada"],
    files: ["avatar": .init(filename: "ada.png", contentType: "image/png", bytes: png)])
try await app.testing().test(.POST, "/profile", headers: upload.headers, body: upload.body) { … }
```

- The headers are the cookies and `Content-Type: multipart/form-data;
  boundary=…`; the body is `fields`, then `files`, then
  `authenticity_token` when a token is known. There is **no**
  `X-CSRF-Token` header: what a browser with JavaScript off sends, so app
  tests exercise the field path. A test that wants Turbo's header adds it.
- `KeyValuePairs` keeps order and allows a repeated name (the hidden `0`
  then the checkbox `1`).
- `Upload` is nested in `TestBrowser`, so CumulusTesting gains no
  top-level type name (ADR 0023).

Rails analogue: `fixture_file_upload` passed in `params:` to `patch` in an
integration test. Rails builds and sends the request in one call; here the
test sends it, as with every other `TestBrowser` request.

### 2. `RouteEntry.uploadLimit: Int?`, printed as `uploads: 10mb`

ADR 0069 decision 4 asks for "a new `RouteEntry` field". It is
`public let uploadLimit: Int?`: the route's limit in bytes, `nil` for a
route without `acceptingUploads`. `cumulus routes` ends the filters cell
with `uploads: 10mb`, after any `formToken: .skip`, writing `mb` or `kb`
when the value is a whole multiple of 1,048,576 or 1,024 and the byte count
otherwise. ADR 0070's `acceptingBody` (#439) may share the field; that is
its call.

No Rails analogue: `rails routes` shows no body limit.

### 3. `.acceptingUploads(upTo:)` on `Resources`, `Resource`, `PostRoute` and `Member` only

ADR 0069 decision 4 lists "`Resources`, `Resource`, `PostRoute` and member
routes (ADR 0057)". It is read narrowly: those three and `Member`. The
modifier sets the limit on the value's POST, PATCH and PUT routes (the
hidden `_method` POST included), never on GET or DELETE.
`NestedResources`, `NestedResource` and `NestedMember` do not get it, and
neither does `Group`: no Prose upload is nested. A port that needs one
files a follow-up.

## Consequences

- #437 (storage) and #439 (JSON bodies) build on these names; #439 decides
  whether `acceptingBody` shares `uploadLimit`.
- `PublicTypeNameTests` sees no new CumulusTesting type name.
