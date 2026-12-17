# 0085 — `RenderedForm` reads an upload form: multipart accepted, a file input decodes as an empty input

**Status:** accepted · 2026-12-16 · extends 0028 decision 2 (and 0079)

Issue #527 (#526 is a duplicate, filed by the #447 session). It was found
while planning #450, the featured image port. ADR 0028 decision 2 gives
every form a round-trip test through `RenderedForm`. #436's plan left upload forms
out, so `RenderedForm` throws `.unsupported` both for
`enctype="multipart/form-data"` and for any named, enabled
`<input type="file">` in the form. In M5, prose-swift's `post_form` (#450)
and the settings forms of #447, #448 and #449 gain file inputs. Every
existing test that reads those forms would throw. Rewriting the tests to
pick fields by hand is the app-side workaround the port rules forbid.

## The surface

The template states the encoding by hand, as plain HTML (ADR 0028):

```html
<form id="post_form" method="post" action={ … } enctype="multipart/form-data" data-controller="autosave">
  …
  <input type="file" id="featuredImage" name="featuredImage"
         accept="image/jpeg,image/png,image/gif,image/webp">
</form>
```

The round-trip test does not change:

```swift
@Test func editFormRoundTrips() throws {
    let form = try RenderedForm(html, id: "post_form")    // multipart is read
    let draft = try form.decode(Post.Draft.self)           // featuredImage == nil
    #expect(form.unsetFields(of: draft).isEmpty)           // a misspelt file input is caught
    var saved = post
    saved.apply(draft)
    #expect(saved == post)
}
```

## Decisions

1. **`enctype="multipart/form-data"` is read**, compared case-insensitively
   as `application/x-www-form-urlencoded` already is. `text/plain` and any
   other encoding are still refused.
2. **A file input decodes as a file input left empty.** A named, enabled
   `<input type="file">` that belongs to the form, `multiple` or not, adds
   no text entry. `decode(_:)` hands its name to `FormDecoder` as
   `MultipartBody.FileField.emptyInput`, which is what the server reads
   when a browser submits the input with no file chosen. So `UploadedFile?`
   decodes `nil`, and a non-optional `UploadedFile` fails with the same
   `FormError` a real request gets. The subscript, `entries` and the
   URL-encoded body still hold the text fields only.
3. **`unsetFields(of:)` treats a file input's name as sent.** A `Draft`
   property named by one of the form's file inputs is not listed, because
   the form does send that name; it is `nil` only because a rendered page
   has no file chosen. A misspelt file input leaves its `Draft` property
   listed, so the check keeps catching it.
4. **A file input in a form that is not multipart throws.** The new
   `RenderedFormError.fileInputWithoutMultipart(name:)` reports it. A
   browser would send only the file's name as text, so this is a template
   bug, and the scanner catches it free of charge.
   `RenderedFormError` is `package`, so the new case adds no public API.

No public member is added to `RenderedForm`. The only change is in what it
accepts.

## Rails analogue and divergence

Rails' `form_with` adds `enctype="multipart/form-data"` by itself when the
form holds a `file_field`, so a Rails test never checks the encoding.
Capybara's `attach_file` is the nearest tool that reads a rendered upload
form. Cumulus templates write the attribute by hand (ADR 0028), so the
scanner checks it (decision 4) where Rails would have inferred it.

## Rejected

- **`RenderedForm.attach(_:to:)` building the multipart request from the
  form**, in the manner of Capybara's `attach_file`. No test needs it:
  `TestBrowser.multipart(fields:files:)` (ADR 0079) already sends uploads.
  Speculative.
- **Public `enctype` and `fileInputNames` properties.** Decisions 3 and 4
  already check what a test would assert with them, and API that doesn't
  exist can't be misused.
- **The template compiler adding the `enctype` when it sees a file
  input.** More magic than it's worth, and it breaks ADR 0028's plain-HTML
  rule.
- **Rewriting prose-swift's tests to skip file inputs.** That is the
  app-side workaround the port forbids.

## Consequences

- Only `Sources/CumulusTesting/RenderedForm.swift` and its tests change.
  `RenderedFormTests`' two refusal cases for multipart and file inputs
  become acceptance cases, and new cases cover decisions 2-4. The doc
  comment's "What it refuses" list changes to match.
- No dependency, no new type name: `PublicTypeNameTests` is unchanged.
- Not modelled, and documented as such: a submitter's `formenctype`.
- Unblocks phase 4 of #450 and the upload forms of #447, #448 and #449.
