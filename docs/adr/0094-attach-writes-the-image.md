# 0094 — `attach` writes the image itself, and every `Attachment` field is in `readonlyFields`

**Status:** accepted · 2026-12-26 · extends 0069 decision 9 · amends 0061
and 0062
· amended by 0112 (`attach` and `purge` on a model that is not registered throw)

Issue #554 (M5). Found in #450's review.

## The need

`save` replaces the whole document. `attach` relied on it to write the image,
and purged the old file afterwards. So with two overlapping requests:

1. request A loads the site, which holds image 1;
2. request B uploads image 2, saves, and purges image 1's file;
3. request A saves its copy, which still holds image 1.

The document now names a file that is gone, and image 2 is an orphan. In
prose-swift that is `SiteSetting.defaultOGImage`, `SiteSetting.email.headerLogo`
and `Identity.avatar`. `Post.featuredImage` was already safe: #450 gave it a
`readonlyFields` entry and an app helper, `Post.save(attachingImage:on:)`,
that wrote it with `updateAll`. Every app would have to know to write that
helper, and `email.headerLogo` could not be listed at all, because ADR 0061
accepts only a top-level field.

## The app developer's code (prose-swift)

```swift
@Model("site_settings")
struct SiteSetting {
    var defaultOGImage: Attachment?
    var email: EmailSettings          // @Embedded, holds headerLogo: Attachment?

    static var readonlyFields: [PartialKeyPath<SiteSetting>] { [\.defaultOGImage, \.email.headerLogo] }
}

// an upload: `on:` is the only change at the call
try await req.attachments.attach(draft.headerLogo, to: \.email.headerLogo, of: &site, on: req.db) {
    try await $0.save(on: req.db)
}

// "Remove logo"
try await req.attachments.purge(\.email.headerLogo, of: &site, on: req.db)

// an image already in storage (an AI image, one sent over MCP)
try await req.attachments.attach(image, to: \.featuredImage, of: &post, on: req.db) {
    try await $0.save(on: req.db)
}
```

## Decisions

### 1. Every `Attachment?` field of a registered model is in `readonlyFields`

Leaving one out stops the app at `app.cumulus.models = …`, and makes
`cumulus db prepare` throw `InvalidReadonlyFields`:

    SiteSetting.readonlyFields: email.headerLogo is an Attachment and is not listed; add \.email.headerLogo, or a stale save can write back an image whose file is gone (ADR 0094)

- Fields inside an `@Embedded` value count. Listing the whole embedded value
  covers them.
- The field's real type is compared, so a type alias cannot hide one. For
  this `@Model` emits `static var fieldKeyPaths: [PartialKeyPath<Self>]`,
  a new `Model` requirement; a hand-written conformance writes it out.
- `attach` and `purge` check their own field before anything is stored, for
  a model left out of `app.cumulus.models`.
- `create` and `insert` still write every field. `PrivateAttachment` is not
  checked: it has no `attach`.

### 2. `readonlyFields` accepts a field inside an embedded value

`\.email.headerLogo` is kept while the rest of `email` is saved, in the same
single atomic write. This amends ADR 0061 decision 1 and ADR 0062. A path
through an optional embedded value, a computed property and `\.id` are still
refused. Listing an embedded value and a field inside it is refused too: one
of the two would mean nothing.

### 3. `attach` takes `on:` and writes the field alone

```swift
public func attach<M: Model>(
    _ file: UploadedFile?, to field: WritableKeyPath<M, Attachment?>, of model: inout M,
    on db: Database, accepting: AcceptedTypes = .images, save: (inout M) async throws -> Void
) async throws
```

The order is: store the file, run `save`, write the field with one
`findAndModify` that returns the previous value, purge exactly that value.
Two uploads at once each purge the image they displaced, so neither leaves an
orphan nor deletes the other's file.

| What happens | New file | Document | Thrown |
|---|---|---|---|
| no file sent | none | `save` only | |
| `save` throws | purged | unchanged | the same error |
| document gone after `save` | purged | none | `ModelNotFound` |
| the image write is refused | kept | saved, old image | `UpdateFailed` |
| the image write's reply is lost | kept | either image | the driver's error |

In the last two rows the new file may be an orphan. A lost reply may hide a
write that happened, and an orphan is better than a document whose image is
gone. MongoKitten's own reply type drops the server's error, so a refusal
would read as "document gone"; Cumulus decodes the reply itself.

### 4. A stored image attaches, and `purge` clears a field

```swift
public func attach<M: Model>(
    _ image: Attachment, to field: WritableKeyPath<M, Attachment?>, of model: inout M,
    on db: Database, save: (inout M) async throws -> Void
) async throws

public func purge<M: Model>(
    _ field: WritableKeyPath<M, Attachment?>, of model: inout M, on db: Database
) async throws
```

`attach` owns the image it is given and purges it when `save` throws.
`purge` unsets the field in one step, removes the file the document held
(which may be newer than the model's copy) and sets the model's field to
`nil`. It does nothing more when there is no document or no image. Like
`updateAll`, it runs no validations and leaves `updatedAt` alone.

## Rails analogue and the divergence

`has_one_attached`, `.attach` and `.purge`. Active Storage keeps the link in
its own table, so saving a stale record cannot touch it. Here the link is a
field of the document. `readonlyFields` gives it the same protection, and the
boot check makes forgetting it impossible.

## Rejected

- **Documenting the `readonlyFields` pattern only.** Each app would repeat
  `Post`'s helper, and the nested logo could not be fixed.
- **Protecting attachments automatically.** `save` would skip a field with
  nothing in the model saying so. ADR 0061 chose a visible list.
- **Changing only `attach`.** A stale `save` anywhere else would still write
  the old image back.
- **Moving the logo to the top level.** It bends the app's model around a
  framework limit.
- **Leaving removal and stored images to the app.** Both had hand-written
  copies of `attach`'s order.

## Touches

- **CumulusDataMacros:** `@Model` emits `fieldKeyPaths`.
- **CumulusData:** `Model`, `readonlyFields` checks and the merge in
  `Model+Write.swift`, new `Model+Attachments.swift`,
  `AttachmentStore+Attach.swift`, `Models`, `IndexPreparer`.
- **Breaking:** `attach` needs `on:`, and a model with an unlisted
  `Attachment?` does not boot. prose-swift's change lands with this one.
- **No new dependency and no migration.** Stored documents do not change.
- **Tests:** `StaleAttachmentSaveTests`, `AttachTests`,
  `AttachmentIntegrationTests`, `ReadonlyFieldsIntegrationTests`,
  `ModelMacroTests`.

## Out of scope

- A crash between the image write and the purge leaves an orphan (ADR 0069).
- An upload that lands between loading a document and deleting it leaves the
  uploaded file behind.
