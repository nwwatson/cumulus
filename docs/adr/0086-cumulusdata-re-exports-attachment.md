# 0086 — CumulusData re-exports `Attachment`, so a template can name it

**Status:** accepted · 2026-12-16 · extends 0051 decision 2 and 0060 (supersedes none)

Issue #537. Found building #450.

## Pulling need (M5)

#450 ports Prose's featured image. The post page and the admin preview
share one responsive `<img>` component, and ADR 0075's `BlobFigure` takes
the same value:

```html
@template(image: Attachment, alt: String, cssClass: String)
<img src={ image.url(ImageVariant.column) } srcset={ image.srcset(ImageVariant.srcset) }
     sizes="(max-width: 768px) 100vw, 768px" alt={ alt } class={ cssClass }
     loading="lazy" decoding="async">
```

That header fails:

    components.responsive_image.html:1:16: error: cannot find type 'Attachment' in scope

A generated template imports `Foundation`, `CumulusData` and `CumulusView`
(ADR 0051 decision 1), while `Attachment` is `CumulusCore.Attachment`.
ADR 0051 decision 2 kept CumulusCore out because nothing in the port named
its types in a template. ADRs 0069 and 0075 then wrote template headers that
do name it, so the records disagree. This ADR settles the disagreement.
#449's avatar and #447/#448's logo and OG image components meet the same
wall.

A template that only binds the value already works today, as in
`@if let image = post.featuredImage { image.url(…) }`. The gap is naming
the type in a prop.

## Decision

1. **CumulusData re-exports the one name**, by a scoped import beside
   ADR 0060's:

   ```swift
   @_exported import struct CumulusCore.Attachment
   ```

   CumulusData already depends on CumulusCore, so nothing new is linked.
   Every file that imports CumulusData sees `Attachment`, templates and
   model files alike. A model file can write `var featuredImage:
   Attachment?` with only `import CumulusData`, as it writes `ObjectID`.
2. **Only that name.** No other CumulusCore type reaches templates.
   ADR 0051's reason for keeping Vapor's names out (`Request`,
   `Environment`) still holds. The variant types a template passes
   (`AttachmentVariant`, `ImageTransform`) are reached as members of the app's own
   `ImageVariant` and the value, and need no name. A later need re-exports one
   name at a time, under its own record.
3. **Collisions stay as ADR 0051 decision 3 says.** An app type named
   `Attachment` still wins in its own module. `CumulusView.RichText.Attachment`
   is nested, so the bare name `Attachment` means the stored file.

## Rails analogue and divergence

In Rails, ERB reaches every constant: `ActiveStorage::Attachment` needs no
import. Swift resolves names per file, so Cumulus picks which names a
template sees. Here it adds one, as ADR 0060 did.

## Rejected

- **Adding `import CumulusCore` to the generated preamble.** That reopens
  ADR 0051 and brings Vapor's whole namespace, including `Request`,
  `Environment` and `Application`, into every template. That is the
  collision risk ADR 0051 named.
- **A `typealias Attachment = CumulusCore.Attachment` in the app.** That is
  the app-side workaround the port forbids, and every app would need it.
- **Moving `Attachment` into CumulusData or CumulusView.** It depends on
  storage and Vapor types in CumulusCore. That is a larger move for one
  name.

## Consequences

- `Sources/CumulusData/Macros.swift` gains one line and a comment, beside
  `ObjectId`'s.
- A test shows a template naming `Attachment` and `Attachment?` in its
  header compiles: a fixture or compiled-golden template.
- A scoped re-export wins over a whole-module import of another module, so
  this adds one collision that ADR 0051 decision 3 doesn't cover. In a
  file that imports both `Testing` and `CumulusData`, as a generated app's
  test files do, the bare name `Attachment` means CumulusCore's type, not
  Swift Testing's. `Attachment.record(…)` then fails with "type
  'Attachment' has no member 'record'", which doesn't name the clash.
  Write `Testing.Attachment` there. The same holds for any third-party
  module with a top-level `Attachment`.
- `PublicTypeNameTests` and the generator are unaffected. A generated app
  sees the name through `Cumulus`'s CumulusData.
- Unblocks #450's `ResponsiveImage` and `BlobFigure`, and the image props of
  #447, #448 and #449.
