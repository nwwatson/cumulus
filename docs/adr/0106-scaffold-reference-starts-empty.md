# 0106 — A scaffolded reference starts empty and is required

**Status:** accepted · 2026-12-26 · amends 0033 (the `references` control);
builds on 0105

Issue #657.

## Pulling need (M6)

`cumulus g scaffold Comment post:references` rendered `postID` as a text box
holding a made-up id, because a new record's reference defaults to
`ObjectID()`. Submitting the untouched form stored a comment that belongs to
no post.

## Decision

The control stays a text input of the id, as ADR 0033 chose. For a
non-optional reference:

- **The new form's box is empty.** The new page and the fields component take
  the text to show as a prop, `postID: String`. The `new` action passes `""`.
  A form shown again after a 422 passes the id that was sent, and the edit
  page passes the stored one.
- **The input is `required`**, so the browser does not send it empty (ADR
  0105).

```swift
func new(_ req: Request) async throws -> some AsyncResponseEncodable {
    render(CommentsNew(comment: Comment(), postID: "", errors: []))
}
```

Every reference input, optional or not, also states an id's shape: 24
hexadecimal characters. An empty or malformed id from a client that skips the
browser's check is a 400 (ADR 0027 decision 3), and nothing is stored.

An id of the right shape that matches no record is still saved. A form that
belongs under its parent (a comment on a post's page) takes the parent from
the URL, where `Post.find` already answers 404.

The model's own `init()` keeps `ObjectID()`: the field is not optional, so it
must hold something until `apply` sets it.

## Rails analogue and the divergence

Rails' scaffold also renders `post_id` as a text field, empty for a new
record because the attribute is `nil`. Here the field cannot be `nil`, so the
form is told what to show. Rails' `belongs_to` also checks that the parent
exists; this does not.

## Rejected

- **A must-exist validation (`.exists(\.postID, in: Post.self)`).** It adds a
  rule and a query on every save, and does not compile until the other model
  exists. It can be added when a guide needs it.
- **A select of existing records.** It loads every record for each form,
  needs the other model first, and the generator cannot know which field
  names a record.
- **An optional reference in every model.** The type would then say a comment
  may have no post.

## Consequences

- `ScaffoldEmitter`: the controller's `new` and `create`, the new and edit
  pages, the fields component and the generated tests. No framework change.
