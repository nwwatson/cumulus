# Issue #629: Port: write Action Text's `[caption or filename]` marker in `PlainText`

Planned 2026-12-24 against prose-swift `1722c8e`, cumulus `d1e28ada`, and
actiontext 8.1.3.1 (what Prose pins).

## Understanding

The code is in **prose-swift** (`app/helpers/PlainText.swift`); cumulus gets
this plan and the ledger tick. `PlainText.from` gives an
`<action-text-attachment>` no text. Action Text's `to_plain_text` first
replaces each one with its own text, then converts the body.

| Element | Rails source (actiontext 8.1.3.1) | Text |
|---|---|---|
| `blob:`, `file:` (both an `ActiveStorage::Blob` in Rails) | `lib/action_text/engine.rb:50` | `[caption]`, else `[filename]` |
| remote image | `attachables/remote_image.rb:39` | `[caption]`, else `[Image]` |
| a URL whose type is not an image's | `attachables/remote_image.rb`, then `MissingAttachable` | the caption alone, or nothing |
| `x_post:`, `youtube_video:` | `attachment.rb:110-116`; the models define no representation | the caption alone, normally nothing |

A blank caption counts as none (`.presence`). The marker goes in as text
before the conversion, so it adds no line break of its own
(`<p>a</p>` + image + `<p>b</p>` is `a\n\n[board.png]b`), and an attachment
between two `<li>` takes no list number.

The issue names only stored attachments. The other kinds arrived with the
Lexxy port (#255) and get Rails' text too.

## Milestone

M5: Prose's search, teasers, meta descriptions, reading time and version
diffs all read this field.

## ADR Coverage

None needed: no cumulus API is added or changed.

## Files to Touch

prose-swift:
- `app/helpers/PlainText.swift`: the marker, and the header's list of
  differences.
- `app/models/Post+Federatable.swift`: comments only.
- `script/rails-oracle/`: the script runs `ActionText::Content#to_plain_text`
  with stand-in records, instead of only the node conversion.
- `Tests/AppTests/PostDerivationsTests.swift` and its `cases.json`.
- `README.md`: one sentence.

cumulus: this file and `docs/issues/m5/README.md`.

## Order of Operations

1. Extend the oracle; check every existing case's answer is unchanged.
2. Add attachment bodies and Rails' answers to the fixture.
3. Write the marker until they pass, then run the gate.

## Test Strategy

Rails' own answers for bodies with a caption, no caption, a blank caption,
several attachments, a gallery, an attachment in a list, a quote and a
paragraph, a newline before one, and each other kind. A test pins the port's
answer where it differs from Rails on purpose, and one pins that a save
stores the marker.

## Stored posts: no backfill

`bodyPlain` is computed on save, so a post or page saved before this change keeps its
old text until its next save. **No backfill is written.** Prose never ran in
production and nothing is imported (#476), and prose-swift has no live site
yet, so only development data is affected. If that stops being true before
this ships, re-save every post and page whose body has an attachment.

For a post that is not re-saved:
- **Search:** captions and filenames are not found. Nothing else about its
  results changes.
- **Federation and webhooks:** nothing is sent because of the deploy. The
  digest reads the stored `bodyPlain`, so a pending `Update` still matches.
  The first save of a published post with an attachment moves `bodyPlain`,
  so it sends one `Update` and one `post.updated` even if nothing else
  changed.
- **Version history:** a version saved earlier has no markers, so its diff
  against the re-saved post shows them as added.

Newsletters compute their plain text at send time and need nothing.

## Behaviour that follows

- A teaser, an excerpt or a meta description can now contain
  `[board.png]`, as in Prose.
- On a members-only or paid post, a caption or filename early in the text
  (the first 300 characters, 155 for descriptions) shows wherever the post's
  teaser or description does: its page and meta tags, the feed, the digest
  mail, a non-member's search snippet and the ActivityPub `content`. As in
  Prose, a search for one anywhere in the body also lists the post.
- Adding or removing an image on a gated post, or changing its caption or
  filename, now sends an `Update`, as in Prose. A swap to a file with the same
  caption or filename still does not (#623's decision).
- A newsletter's text part names an image whose file is missing or private by
  its caption. Its key is never written.
- A page whose only content is an attachment that resolves to nothing renders
  an empty content `div`, as Prose does, where it rendered none.

## Non-Goals

- Copying Rails' parsing of the marker as HTML, which drops markup typed
  into a caption. The port keeps it as typed.
- Looking up whether an attachment's record still exists. `PlainText` takes a
  string and reads no database.
- `PostContext` (AI prompts), which ports a different Rails method.

## Complexity Assessment

Low, as labelled.
