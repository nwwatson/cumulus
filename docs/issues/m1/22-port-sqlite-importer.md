---
title: "Port: SQLite→Mongo importer — Rails-side `prose:export` (rendered rich text, files) + Swift-side `import` into the ODM"
labels: [complexity:high, area:port, kind:feature]
depends_on: [21-port-public-models, 06-index-migrations-db-prepare]
---
## Milestone & why now
M1 acceptance is "the **real** blog content". PRD §8 Q5 leans "app-repo
script; it dies after the migration" — adopted here: nothing lands in
cumulus. Two halves, because the hard part is on the Rails side: Action
Text bodies contain `<action-text-attachment sgid="…">` tags whose sgids
are signed with `SECRET_KEY_BASE` and resolve only inside Rails (blobs,
`XPost` embeds, `YouTubeVideo` embeds — `structure.sql:22, 116, 118`).
Rails must render them. This also runs the sanitizer on the Rails side
(`post.content.to_s` renders through `ActionText::ContentHelper`, with
`config/initializers/action_text.rb`'s allow-list), so what arrives in
Mongo is already the sanitized HTML Prose serves today — the honest M1
answer to the epic's "#16 boundary" note: the boundary is crossed once,
by Rails, for owner-authored content; #16 stays M5 for user rich text.

## App-developer API
```bash
# prose-rails (a rake task added to that repo, lib/tasks/prose_export.rake)
bin/rails prose:export[/tmp/prose-export]
#   → posts.jsonl, categories.jsonl, tags.jsonl, identities.jsonl, pages.jsonl, site_settings.jsonl
#   → files/<blob key>.<ext> for featured images, avatars, default OG image, inline body images
#   posts.jsonl rows carry: rendered `content_html` (attachments expanded, sanitized, image src rewritten
#   to files/…), `content_plain`, `toc` (from TocExtractor with anchors applied), the ids of category/tags/author

# prose-swift
swift run prose import /tmp/prose-export      # a swift-argument-parser command in the App target, or a script target
#   → inserts via the ODM, maps SQLite integer ids → ObjectIDs (stable per run, recorded in a map file),
#     copies files/ into public/uploads/, rewrites paths, refuses to run on a non-empty database without --replace
```

## Rails analogue / deliberate divergence
No analogue — a one-off. Divergences worth stating: ids are regenerated
(ObjectID), references re-pointed via the id map; `users` collapses into
`Identity.isAuthor`; markdown bios are rendered by Commonmarker at export
(`MarkdownRenderer`, unsafe: false) into `bioHTML`; timestamps are carried
over verbatim (the sitemap's `lastmod` must not change on import).

## Acceptance Criteria
- [ ] `prose:export` writes the six JSONL files and `files/`; every
      `<action-text-attachment>` in every live post/page body is expanded
      (grep the output for the tag: zero hits) and every `<img src>` in a
      body points at `files/…` that exists.
- [ ] Export renders `content_html` through Action Text's sanitizer with
      the app's allow-list (X-post `blockquote`/`iframe` survive per
      `action_text.rb`; `<script>` in a fixture body does not).
- [ ] `prose import` on an empty database inserts every row, with counts
      printed per collection equal to the JSONL line counts; run twice
      without `--replace` it refuses; with `--replace` it drops and
      re-imports and the counts match again.
- [ ] Unique indexes (06) are created *before* insert so a duplicate slug
      in the export fails loudly with the slug named.
- [ ] Referential integrity: every `categoryID`/`tagIDs`/`authorID`
      resolves (a post-import check queries for dangling ids and reports
      zero); a post whose Rails category was deleted imports with `nil`.
- [ ] Status/visibility enums map by name; `published_at` and timestamps
      are UTC `Date`s equal to Rails' `iso8601` output.
- [ ] Featured images and avatars land under `public/uploads/` and the
      model paths resolve to 200s through `FileMiddleware` (originals
      only — PRD §6: variants are M5).
- [ ] The importer is documented in prose-swift's README as a one-shot,
      with the command sequence the demo (27) runs.

## Tests
prose-rails: a Minitest for the export task over the existing fixtures
(attachment expansion, sanitizer). prose-swift: Mongo integration (skips
cleanly) importing a checked-in three-post sample export; the
referential-integrity check; the refuse/replace behaviour.

## Out of scope
Comments, loves, subscribers, newsletters, memberships, users, sessions,
post versions, post views, chats, API tokens (later milestones re-run the
export with more tables, or M5 migrates incrementally). A generic
`cumulus import` (PRD §8 Q5, rejected). Image variants. Two-way sync.
