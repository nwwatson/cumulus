---
title: "Port: reading list — bookmarks in localStorage or the account, JSON endpoints and the import on sign-in"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [12-core-json-and-bearer-auth]
---
## Milestone & why now
M5, track E, kept only if owner decision 1 keeps the reading list.
prose-swift has no bookmarks, no `/reading-list` page and no masthead
link.

Prose's behaviour:
- **Model** (`app/models/reading_list_item.rb`): identity and post,
  unique per pair, at most 500 per identity (`MAX_ITEMS`, a validation
  on create).
- **Identity** (`identity/reading_listable.rb`): the list shows live
  posts only, newest saved first; `bookmark!` is find-or-create;
  `unbookmark!` takes an id so a since-unpublished post can be removed;
  `import_reading_list!` skips unknown, unpublished and already-saved
  ids, keeps the newest that fit under 500, and inserts oldest first so
  the order holds (`:32-45`).
- **Routes** (`config/routes.rb:54-58`): `GET /reading-list`;
  `GET /reading-list/posts?ids=` (cards for an anonymous list, into the
  `reading_list_posts` frame, at most 500 ids, order kept,
  `reading_list_posts_controller.rb`); `POST /reading-list/items`
  (`post_id`, 201, or 404 for a post that is not live, or 422 when
  full); `DELETE /reading-list/items/:post_id`; `POST
  /reading-list/import` (`post_ids`). The three writes answer JSON
  `{post_ids}` and 401 JSON without an identity
  (`concerns/reading_list_json.rb`).
- **Layout** (`helpers/reading_list_helper.rb:5-16`): a `<meta
  name="reading-list">` with `content="account"`, a per-identity key, the
  saved ids and the two URLs; or `content="local"`.
- **Client** (`lib/reading_list.js`, 137 lines; `bookmark_controller.js`;
  `reading_list_controller.js`): anonymous ids live in localStorage under
  `reading_list`; on the first signed-in page the local ids are imported
  and cleared, and kept for a retry if the import fails (`:78-93`).
  Bookmark buttons sit on the post page and on cards
  (`posts/show.html.erb:33`, `posts/_post.html.erb:26`). Writes send
  `X-CSRF-Token` (`lib/request.js:9`).

Prose never ran in production, so there are no saved lists to carry
over. The JS assumes integer ids (`reading_list.js:38`,
`bookmark_controller.js:8`); the port's ids are hex ObjectIDs.

## App-developer API
App code. JSON answers and JSON bodies are draft 12's:
```swift
static let readingList = Resource("reading-list", show: ReadingListController.show)
// Rails nests `items` (param :post_id), `posts` and `import` under the singular
// resource. Whether ADR 0057/0064's nesting can hang `Resources` under a
// `Resource` is checked first; if not, that is a routing gap filed before the port.
// The three writes answer JSON {post_ids} through draft 12's JSON response.
```

## Rails analogue / deliberate divergence
A straight port. Ids in the meta tag, localStorage and JSON are hex
strings; `parseIds` accepts only 24-hex-character strings. The 500 cap is
checked before insert, as in Prose, so two concurrent saves at 499 can
reach 501; the unique index still prevents duplicates.

## Acceptance Criteria
- [ ] `ReadingListItem` with a unique index on `(identityID, postID)` and
      an index on `(identityID, createdAt)`. Saving the same post twice
      (two concurrent requests included) keeps one row. Test.
- [ ] `POST /reading-list/items` with a live post answers 201 and the
      ids newest first; a draft, a post not yet due or an unknown id is
      404; the 501st save is 422 with Prose's message. Tests.
- [ ] `DELETE /reading-list/items/:post_id` removes the item even when
      the post is no longer live, and answers the ids. Test.
- [ ] Import skips unknown, not-live and already-saved ids, keeps the
      newest that fit under 500, and stores them so the list order
      matches the browser's. Test with 3 saved and 499 imported.
- [ ] Every write without an identity answers 401 JSON; every write
      checks the form token from `X-CSRF-Token`; a malformed id is 404,
      not 500. Tests.
- [ ] `GET /reading-list` lists a signed-in reader's live posts, newest
      saved first; for an anonymous reader it renders the frame.
      `GET /reading-list/posts?ids=` renders cards for at most 500 valid
      live ids, in the given order, ignoring the rest. Tests.
- [ ] Every page carries the `reading-list` meta: `account` with the key
      `identity-<hex>`, ids and URLs when signed in, else `local`. Test.
- [ ] Bookmark buttons on the post page and cards are hidden until the
      controller connects and expose `aria-pressed`. Test of the markup.
- [ ] The three JS files port with hex-string ids; manual check, recorded
      in the PR: save two posts signed out, sign in, and see both in the
      account list with localStorage cleared.

## Tests
prose-swift `AppTests` against a real Mongo through `TestBrowser`. The
JavaScript has no automated tests in Prose; the manual check covers it.

## Out of scope
- Sharing lists, notes on items, or a cap other than 500.
- Fragment caching of cards (ADR 0068).
