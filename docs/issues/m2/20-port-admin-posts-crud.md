---
title: "Port: admin posts — index, new/create, edit/update, destroy; publishing makes a post live"
labels: [complexity:high, area:port, kind:feature]
depends_on: [15-generate-model-controller-scaffold, 05-odm-save-update-delete, 06-odm-validations, 07-odm-callbacks, 09-routes-crud-verbs-namespace, 10-form-decoding-and-outcomes, 13-form-builder, 17-risk-admin-html-before-sanitizer, 19-port-admin-layout]
---
## Milestone & why now
M2's acceptance line. Port `admin/posts_controller.rb`:
- actions: index, new, create, edit, update and destroy, with
  `preview` and `set_chat` dropped;
- the HTML branch of `concerns/admin/editor_resource.rb`;
- the views `admin/posts/{index,new,edit,_form}.html.erb`, plus the
  M2 fields from `_settings_fields.html.erb`.

Start from `cumulus g scaffold Post … --namespace admin` output (draft
15). Record each edit needed to reach Prose's behaviour; each is
evidence about the generator, filed against 15.

Decisions recorded here (survey findings):
1. **Plain form submit, not autosave.** Prose's editor never submits a
   normal form. `autosave_controller.js` debounces a JSON POST/PATCH,
   and the HTML redirect/422 branch only runs in its tests. M2 ports
   the HTML branch: Save button, then redirect to edit with a notice,
   or 422 with errors. The autosave JSON flow and the full-screen
   `admin_editor` layout are fenced (M4, alongside versioning, which
   shares the drawer).
2. **Publishing sets `publishedAt`.** In Prose, choosing "Published"
   in the admin form submits a blank `published_at`. `Post.live`
   requires `published_at <= now`, so an admin-published post never
   appears publicly. Only `publish!` (API/MCP/job) defaults it. The
   port sets `publishedAt = now` when the status becomes `.published`
   and `publishedAt` is nil. This is a deliberate fix of a Prose bug.
   File it upstream in prose-rails as well.
3. **Fields in M2:**
   - included: title, subtitle, body, status (draft or published),
     publishedAt, slug (blank means auto), metaDescription, category
     (select over `Category.ordered`), featured, showTOC;
   - fenced: tags (inline creation is a JSON endpoint plus a Stimulus
     picker, M4), visibility (M5), mailing lists (M3), featured image
     (M5), and the `scheduled` status (M3, with
     `PublishScheduledPostsJob`). The enum keeps the case; the form
     doesn't offer it.
4. **The body editor** follows draft 17's decision. If HTML is trusted,
   the first choice is to vendor Lexxy's JS via importmap, with no
   Node. The fallback is a `<textarea>` of HTML. Either way, the
   decision is recorded here before the work starts.
5. **Write-side derivations**, run in callbacks (07):
   - `bodyPlain` from the body HTML;
   - `readingTimeMinutes = max(ceil(words / 238), 1)`;
   - `tableOfContents` and heading anchors, which M1 took from the
     importer and M2 must recompute on save.

   There is **no HTML parser in the dependency graph** (prime
   directive 3). If a careful tag-stripping and h2–h4 scanner in app
   code can't meet the criteria below, stop and file a `kind:gap`
   before continuing.

## App-developer API
```swift
struct Admin.PostsController {
  func index(_ req: Request) async throws -> Rendered            // ?status= filter tabs; ?search= via Post text index
  func new(_ req: Request) async throws -> Rendered
  func create(_ req: Request) async throws -> FormOutcome
  func edit(_ req: Request, slug: String) async throws -> Rendered
  func update(_ req: Request, slug: String) async throws -> FormOutcome
  func destroy(_ req: Request, slug: String) async throws -> FormOutcome
}
```

## Rails analogue / deliberate divergence
These are the Rails files themselves; the divergences are decisions
1–5 above.

## Acceptance Criteria
- [ ] `GET /admin/posts`:
  - lists posts by `updatedAt` descending;
  - has All, Published and Drafts tabs (`?status=`) and `?search=`
    (the M1 text index);
  - shows the "New post" button and the empty state;
  - has no pagination, matching Prose.
- [ ] Create, valid: creating a post with only a title redirects (303)
      to its edit page with "Post created." and stores a slug derived
      from the title, `status == .draft` and the author set from the
      current user.
- [ ] Create, invalid: a blank title or an over-long meta description
      re-renders with 422, the submitted values and Prose's messages.
      A user-supplied colliding slug shows "Slug has already been
      taken".
- [ ] Publish: updating with `status = published` and no date sets
      `publishedAt` to now. The post then appears at `/posts/<slug>`,
      on `/` and in `/feed` **without a restart**. This is a request
      test against the public routes.
- [ ] Publish with an explicit past `publishedAt` keeps that date.
      Setting the status back to draft removes the post from the public
      routes and keeps `publishedAt`.
- [ ] Derivations on save:
  - `bodyPlain` contains no tags or entities;
  - `readingTimeMinutes` matches Prose's formula on a fixture body;
  - TOC entries and anchors match Prose's `TocExtractor` on a fixture
    with duplicate headings (dedupe suffixes) and fewer than three
    headings (TOC hidden).
- [ ] Destroy (`data-turbo-method="delete"` with confirm) removes the
      post and redirects to the index with "Post deleted."
- [ ] All `/admin/posts` routes redirect to login when signed out.
      Writes without a CSRF token are rejected.
- [ ] Draft 17's decision is recorded at the top of this issue, and
      the body round-trips through edit unchanged.

## Tests
prose-swift request tests against Mongo, plus whole-document view pins
for index, new and edit, following M1's style.

## Out of scope
- Autosave.
- Preview.
- Versions (M4).
- AI drawer, featured image and paste embeds (M5).
- Tags and the categories CRUD (M4).
- Scheduled publishing (M3).
- Post notification mail, webhooks and ActivityPub (M3).
