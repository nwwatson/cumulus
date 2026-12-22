# Issue #623: Port: federate an ActivityPub Update when only a body attachment changes

Planned 2026-12-21 against prose-swift `fe6fcfa` (origin/master, with #608 and
#605 merged), cumulus `e55c1e5c` and prose-rails `c176ff7`. Nothing was built
or run for this plan; every claim below was read from source.

## Understanding

The work is in **prose-swift**, not in cumulus. The worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-623` already exists on
branch `issue-623-ap-attachment-update`, cut from `origin/master`. Build
there. Never switch branches in the main `prose-swift` checkout or in another
`prose-swift-*` worktree.

`Post.federatedDigest` (`app/models/Post+Federatable.swift`) hashes `title`,
`subtitle`, `bodyPlain` and `visibility`. It is used twice:

1. `federationAction(from:)` compares the digest of the post before and after
   a write. A published post whose digest moved, with no status change, gets
   an `Update`.
2. `federate(...)` puts the digest in the delayed `FederatePostJob`. When the
   job runs two minutes later it sends nothing if the post's digest is no
   longer that value (a newer `Update` is waiting).

A stored body image is an empty `<action-text-attachment sgid="blob:<key>" …>`
element. The port's `PlainText.from` gives it no text (its `default` branch
returns the element's inner text, which is empty). So adding, removing or
swapping an image leaves `bodyPlain`, and the digest, unchanged. Since #608,
ActivityPub `content` carries `<img src="<absolute URL>" alt="<caption or
filename>">` for each such image, so followers keep stale `content`.

**The fix:** the digest also covers the body's stored images, exactly the
values `ProseAttachments.article(_:urls:)` reads to build the `<img>`: the
key, the filename and the caption, in body order.

### Rails analogue (checked; the issue's comment is only half right)

- `app/models/post/federatable.rb:38-40`: `federated_attributes_changed?` is
  `saved_change_to_title? || saved_change_to_subtitle? ||
  saved_change_to_body_plain? || saved_change_to_visibility?`. So Rails keys
  on the same four columns, as the issue comment says.
- But Rails' `body_plain` is `content.to_plain_text`
  (`app/models/post/searchable.rb:56-57`), and Action Text 8.1.3.1 (the
  version in `Gemfile.lock`) renders each attachment into that text:
  `ActionText::Content#to_plain_text` calls `render_attachments(&:to_plain_text)`
  (`lib/action_text/content.rb:131-133`), and for an `ActiveStorage::Blob`
  that is `"[#{caption || filename}]"` (`lib/action_text/engine.rb:50-52`).
- So **Rails does send an `Update` when an image is added or removed, or when
  its caption changes**: `body_plain` gains, loses or changes a
  `[caption-or-filename]` marker. Rails misses only a swap to another blob
  with the same filename and caption.
- The port's gap is therefore wider than Rails'. Its cause is that the port's
  `PlainText` does not write the `[…]` marker for an attachment element, a
  difference `PlainText.swift`'s header ("ported rule for rule") does not
  list.

This plan fixes the digest, as the issue asks, and does **not** change
`PlainText` (see Non-Goals and the open questions). The result is a
deliberate difference from Rails in mechanism, and a superset of Rails in
behaviour: every edit Rails federates is federated, plus the same-filename
swap. The doc comment records this.

### Decisions this plan makes

- **D1. What is hashed per image.** For each element of
  `RichText.attachments(in: bodyHTML)` with `kind == .blob` for which
  `Attachment(rebuiltFrom:)` succeeds: `image.key.description`,
  `image.filename`, and the caption (`nil` or blank as empty, matching
  `article`'s `caption.flatMap { $0.isBlank ? nil : $0 }`). These are the
  three inputs of the rendered `<img>`. The rendered URL is not hashed: it
  depends on `APP_URL`. An element that does not rebuild (bad key, content
  type outside the four image types) is skipped, as `article` renders nothing
  for it. No storage lookup is made: the digest stays synchronous, and a
  forged or private key that rebuilds only costs one `Update` whose `content`
  did not change.
- **D2. Only a public post's images count.** A members-only or paid post
  federates its teaser and a link (`Article.content`), never the body, so an
  image edit there changes nothing federated. `FederatePostJob` already loads
  attachments only when `visibility == .public`; the digest follows the same
  rule. Going public or gated changes `visibility`, which is already hashed.
- **D3. A post with no images keeps today's digest, byte for byte.** The
  image entries are appended after the four fields, and nothing is appended
  when there are none. The digest is not stored on the post. It lives only
  in pending `FederatePostJob` payloads, for about two minutes. So:
  - No post re-federates on its next save after the deploy: "before" and
    "after" are both computed by the new code at save time.
  - A pending `Update` enqueued by the old code for a post **without** body
    images still matches after the deploy and is sent.
  - A pending `Update` enqueued by the old code for a public post **with**
    body images no longer matches, so that one `Update` is dropped. This is
    limited to edits made in the two minutes before a deploy, and the next
    federated edit of the post sends the current state. The plan accepts
    this and does not add a legacy-digest fallback (open question 2).
- **D4. Encoding.** Each added string uses the existing rule (UTF-8 byte
  count, `:`, bytes). Four fields followed by zero or more triples parses one
  way only, so no two inputs collide.

### Known remaining gap (not fixed here)

`content` is the body HTML, and the digest still does not see an edit that
changes only formatting, a link's `href`, or the position of an image among
unchanged text. Rails has the same gap. See Non-Goals.

## Milestone

M5 (the issue's own statement; found while planning #608). The Prose need:
Prose's fediverse followers see an edited post's images, which is the
behaviour of `post/federatable.rb` plus `article_serializer.rb#full_html`.
#608 put the images into `content`; without this issue an image-only edit
never reaches followers.

## ADR Coverage

No new API surface. The change is app code in prose-swift and uses only
existing cumulus API: `RichText.attachments(in:)` and
`Attachment(rebuiltFrom:)` (ADR 0075). No cumulus source changes.

## Files to Touch

All paths are in `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-623`
unless marked.

- `app/models/Post+Federatable.swift` — `federatedDigest` appends the public
  post's body images (D1–D4); the type comment's "digest of the four
  federated fields" and the property's doc comment are rewritten to say what
  is hashed, why (Rails' `body_plain` carries `[caption or filename]`, the
  port's does not), and that a post without images hashes as before. The
  type comment's summary line ("editing a published post's title, subtitle,
  body or visibility") gains "or body images". Add `import CumulusView` if
  `RichText` does not resolve without it (`ProseAttachments.swift` imports
  it).
- `app/jobs/FederatePostJob.swift` — comment only: "federated fields" in the
  header's fourth bullet stays true; no code change. Touch it only if the
  wording needs "or images" to stay accurate.
- `Tests/AppTests/PostFederationTests.swift` — extend `digest()`; add the
  admin-save tests (see Test Strategy).
- `Tests/AppTests/FederatePostJobTests.swift` — add the end-to-end test that
  an image-only edit delivers an `Update` whose `content` has the `<img>`,
  and the stale-digest test for an image change.
- cumulus `docs/issues/m5/README.md` (this cumulus checkout, in the cumulus
  PR that carries this plan) — tick #623's box, or add and tick one if it has
  none (CLAUDE.md progress-tracking rule). Check the file first.

No view, route, model field, index or migration changes.

## Order of Operations

1. In `prose-swift-623`, run `git fetch origin && git merge origin/master`
   if master has moved since `fe6fcfa`. Confirm the main cumulus checkout
   (`/Users/nwwatson/Projects/full-stack-vapor/cumulus`, the `../cumulus`
   path dependency) is at or past cumulus `e55c1e5c`; do not change its
   branch if another session holds it, and say so instead.
2. Write the failing tests first (Test Strategy 1–5). Run
   `swift test --filter PostFederationTests` and
   `swift test --filter FederatePostJobTests`; the new cases fail and the
   literal-pin case (Test Strategy 1a) passes already.
3. Change `federatedDigest`. Shape (the implementer writes it; this is the
   contract):
   - Start from the four fields as today.
   - If `visibility == .public`, for each
     `RichText.attachments(in: bodyHTML)` where `kind == .blob` and
     `Attachment(rebuiltFrom:)` is non-nil, append `key.description`,
     `filename`, and the caption (blank or `nil` as `""`), each
     length-prefixed like the fields.
   - Hash as today. Do not add a version prefix or a count field: either
     would change every post's digest and break D3.
4. Rewrite the doc comments (Files to Touch). State the Rails facts with
   their file and line references from Understanding.
5. Run the two suites again; all pass. Then the repo's gate for prose-swift
   (`bin/check` there if present, else `swift format lint`, `swift build`,
   `swift test`). Mongo must be reachable or the suites skip: a skipped run
   is not a pass, say which happened.
6. Linux probe: `bin/linux-check --app ../prose-swift-623` from the cumulus
   checkout. The change has no platform-specific code, so a failure there is
   most likely unrelated; report it either way.
7. Open the prose-swift PR. In the body: the Rails finding (Rails federates
   add/remove/caption through `body_plain`; the port did not), D3's
   one-`Update` deploy window, the remaining gap, and the gate result.
   Tick the cumulus ledger box.

## Test Strategy

Swift Testing, real MongoDB (`CUMULUS_TEST_MONGO_URL`), no mocked driver.
Both suites already carry
`.enabled("MongoDB unreachable …") { await TestDatabase.isReachable() }`, so
new cases skip cleanly without Mongo. Use
`BodyAttachmentsTests.element(key:caption:)` for the element (it writes
`filename="board.png"`, `content-type="image/png"`); a key is any 32
lowercase hex characters for the pure tests, since the digest makes no
storage lookup.

**`PostFederationTests`** (suite "Post federation triggers")

1. Extend `digest()` ("each federated field changes the digest; the others do
   not"), or add `digestCoversBodyImages()` beside it. Pure, no database:
   a. **Deploy pin (D3):** `Fixtures.post(title: "Hello", subtitle: nil,
      bodyPlain: "Body")` (public, default body `<p>x</p>`) has digest
      `c473fbead9ee09ff34b906fcdd1b1c75eec8ea15c8cae1cafd4afc91e4736587`
      (SHA-256 of `5:Hello0:4:Body6:public`, computed with `shasum -a 256`
      for this plan). This passes before and after the change; it is the
      proof that posts without images keep their digest. If it fails before
      the change, the fixture's defaults differ from what this plan read:
      recompute from the old code, do not adjust the new code to fit.
   b. With `bodyPlain` held fixed and only `bodyHTML` changed: adding an
      element changes the digest; removing it restores the original;
      a different key changes it; a different caption changes it; caption
      `nil` and caption `""` are equal; two images in the other order change
      it; a different `filename` changes it.
   c. Changes that are not federated leave it alone: a different `width` or
      `alt` attribute on the element; an element with a content type that
      does not rebuild (`application/pdf`) or a key that is not 32 hex
      characters.
   d. D2: on a `membersOnly` post, adding an element does not change the
      digest.
2. `imageOnlySaveSendsUpdate` — through the admin form, as
   `federatedChangeSendsUpdate` does: insert the published post
   (`Self.post`), `Self.save(app, "live", &browser) { $0["bodyHTML"] =
   "<p>The body.</p>" + element }`, expect exactly one `FederatePostJob`,
   `.update`, with `digest == saved.federatedDigest`; assert
   `saved.bodyPlain == "The body."` so the test proves the image, not the
   text, moved the digest. Then a second save that swaps the key adds a
   second job, and a third that removes the element adds a third. This is
   acceptance criterion 1 (add, replace, remove).
3. `unchangedSaveOfPicturedPostSendsNothing` — a published post whose stored
   body already has the element (insert it sanitized, with matching
   `bodyPlain`); `Self.save(app, "live", &browser)` with no change, and again
   as an autosave; then a tag-only save. Expect no job. This is acceptance
   criterion 2 for a post with an image: it proves the textarea round trip
   and the second sanitize do not move the digest.
   The existing `nonFederatedChangesSendNothing` and
   `publishFromAdminSave` keep covering the no-image case unchanged.

**`FederatePostJobTests`**

4. `imageOnlyEditDeliversUpdate` — modelled on `createCarriesTheImage`:
   `configureTemporaryRoot(variants: ImageVariant.self)` (the helper sets no
   storage root), a follower, a real stored PNG, a published public post
   without it; `Self.edit(app, db, now: t0) { $0.bodyHTML = … with the
   element }`; drain at `t0 + 120`; the one delivered activity is an
   `Update` whose `object.content` contains `<img src="<absolute URL>"
   alt="…">`.
5. `staleUpdateAfterImageChangeSendsNothing` — like `staleUpdateSendsNothing`:
   edit the title with federation at `t0`, then add an element with
   `federate: false`; drain at `t0 + 120`; nothing is delivered. This pins
   the job's side of the digest.

**Existing tests:** none should need to change. `federatedChangeSendsUpdate`,
`staleUpdateSendsNothing`, `tagOnlySaveKeepsThePendingUpdate` and
`burstCoalescesToTheLastUpdate` use bodies without attachments, whose digest
is unchanged (D3). A change to any of them is a sign D3 was broken, not a
test to update.

**Mutants the new tests must kill** (check each by hand before the PR):
drop the caption from the hash (1b fails); drop the `visibility == .public`
guard (1d fails); hash `alt` or `width` (1c fails); always append a count or
prefix (1a fails); sort the entries (1b order case fails).

No goldens, no generator tests, no cumulus tests.

## Non-Goals

- **Do not change `PlainText`** to write `[caption or filename]` for an
  attachment, even though that is what Rails does and would also close most
  of this gap. It would change stored `bodyPlain`, and with it search text,
  teasers, meta descriptions, reading time and version diffs, and it would
  still miss a same-filename swap. It deserves its own issue and an oracle
  check (open question 1).
- **Do not hash `bodyHTML`** in place of `bodyPlain`. It would catch
  formatting-only, link-only and image-move edits, but it is a wider
  behaviour change than this issue, and Rails does not federate those.
  Suggest a follow-up if the owner wants it (open question 3).
- No legacy-digest fallback in `FederatePostJob`, no version field on the
  job payload, no stored digest on `Post`, no migration or backfill.
- No storage lookup in the digest, and no `async` on `federatedDigest` or
  `federationAction(from:)`.
- No change to `ProseAttachments.article`, `ActivityPubDocuments`,
  `activity_pub/image.html`, the outbox, or any of the seven
  `post.federate(...)` call sites.
- Nothing for X or YouTube embeds or galleries (#255): embeds are HTML pasted
  into the body today, and `bodyPlain` already sees their text.
- No change to webhooks (`Post+Webhookable.swift`), pages or newsletters.
- No cumulus framework change and no ADR.

## Risks

- **A spurious `Update` on a no-op save** if the admin form's round trip
  changed an element's key, filename or caption. Read: `post_fields.html`
  writes the stored HTML into a plain `<textarea name="bodyHTML">`, and
  `deriveBodyFields` sanitizes canonical HTML again, which should be
  idempotent. Test 3 is the proof; if it fails, stop and report rather than
  loosening the digest.
- **The deploy window (D3):** one dropped `Update` per public post with body
  images edited in the two minutes before the deploy. Named in the PR body.
- **`filename` missing on an element.** `Attachment(rebuiltFrom:)` turns it
  into `upload`, and the digest hashes the rebuilt value, so an element
  gaining an explicit `filename="upload"` does not move the digest. Hashing
  the raw optional instead would. Use the rebuilt attachment.
- **Import.** `RichText` lives in `CumulusView`; `Post+Federatable.swift`
  does not import it today. Swift 6.4 warns on a conformance or member used
  through an unimported module in some cases; prose-swift does not treat
  warnings as errors, but add the import rather than rely on a transitive
  one.
- **Cross-repo state.** The build uses the main cumulus checkout as
  `../cumulus`. If it is behind `e55c1e5c`, #608's API may be missing and the
  build fails for reasons unrelated to this change.
- **Mongo absent** makes every new database test skip, which looks like a
  pass. The pure digest test (1) still runs.

## Complexity Assessment

low — one computed property in one app file plus tests, no API, schema or
framework change. `complexity:low` is right. The only part that needed care
was the planning: the Rails analogue differs from the issue's comment, and
the digest's encoding was chosen so existing posts and pending jobs are not
disturbed.

## Open questions for the owner

1. **Port Rails' attachment marker in `PlainText`?** Rails' `body_plain` has
   `[caption or filename]` for each stored image; the port's has nothing.
   That affects search, teasers and reading time, not only federation.
   Recommended: a separate issue. This plan does not depend on the answer.
2. **Is losing one pending `Update` at deploy acceptable (D3)?** It affects
   only a public post with body images edited in the two minutes before the
   deploy. The alternative is a second, legacy digest the job also accepts,
   which stays in the code for good. Recommended: accept the loss.
3. **Should formatting-only, link-only and image-move edits federate?**
   They change `content` but not the digest, in Rails too. Recommended: leave
   as is unless a real case appears; if wanted, a follow-up that hashes the
   body HTML.

## Owner Decisions (2026-12-21)

The owner approved the build with the planner's recommended answers:

1. Porting Rails' `[caption or filename]` marker into `PlainText` is a separate issue: filed as #629. This plan does not change `PlainText`.
2. One pending `Update` for a pictured public post edited in the two minutes before the deploy may be dropped. No legacy-digest fallback.
3. Formatting-only, link-only and image-move edits stay unfederated, as in Rails.

## Review Amendments (2026-12-22, owner-approved)

The review of nwwatson/prose-swift#90 at 19e8575 found nothing blocking. The
owner asked for its four non-blocking findings to be fixed before the merge:

- **N1. Hash the content type.** Each body image also contributes
  `image.contentType.rawValue`: the `src` extension and the storage lookup
  both come from it. Posts without images keep their digest, so the deploy
  pin must not change. Correct "three inputs" in the doc comment. Test: a
  content-type-only change (`image/png` to `image/jpeg`) moves the digest.
- **N2. Missing files.** No code change (decision D1 stands). The PR body's
  known limits name both directions: one `Update` with unchanged `content`
  for a key with no public file, and none when a file leaves storage outside
  an edit.
- **N3. Pin the `blob` filter.** Test: an element of another attachment kind
  with a 32-hex id and an image content type leaves the digest alone, and
  the test fails when the filter is dropped.
- **N4. One caption rule.** `ProseAttachments.article` and the digest call one
  shared helper for "blank caption counts as none". Rendered output does not
  change.
