---
title: "Port: X and YouTube paste embeds — oEmbed lookup, stored embeds, and inserting them into a post body"
labels: [complexity:medium, area:port, kind:feature]
depends_on: []
---
## Milestone & why now
M5, track B. The port already renders an embed that is in a body:
`HTMLSanitizer.post` keeps a `www.youtube.com/embed/` iframe
(`app/models/Post+Sanitizer.swift:12-18`) and the post page runs
`x-post-widget` over the body (`posts/show.html:46,52`). What it can't do
is make one: an author pasting a tweet or video link into the editor gets
the bare URL. #255 (Lexxy) needs the endpoints this draft adds.

Prose's behaviour:
- **Routes:** `resources :x_posts, only: [:create]` and
  `resources :youtube_videos, only: [:create]` under `/admin`
  (`routes.rb:106-107`).
- **Client** (`paste_embed_controller.js`): on paste of text matching
  `x.com|twitter.com/<user>/status/<id>` or a YouTube watch, embed,
  `youtu.be` or `m.youtube.com` URL (`:5-8`), it cancels the paste, POSTs
  `{url}` as JSON and inserts an `<action-text-attachment sgid content>`
  with the answered HTML into Lexxy (`:38-39`, `lib/action_text.js:3-9`).
  The form wires both URLs (`admin/posts/_form.html.erb:19-21`).
- **Lookup** (`concerns/oembed_attachable.rb:9-17`): normalize the URL,
  reject an invalid one, then `find_or_create_by(url:)`, fetching oEmbed
  only for a new record.
  - X: `twitter.com` → `x.com`, query dropped (`x_post.rb:6-8`);
    `publish.twitter.com/oembed?url=…&omit_script=true`; stores `html`,
    `author_name`, the username from `author_url` (`:10-18`).
  - YouTube: the video id from the four URL shapes, canonical
    `https://www.youtube.com/watch?v=<id>`; invalid without an id
    (`youtube_video.rb:7-41`); `youtube.com/oembed?…&format=json`; stores
    `title`, `author_name`, `thumbnail_url`.
- **Fetch** (`services/oembed_fetcher.rb`): Net::HTTP, TLS, and the parsed
  JSON, or `{}` on any error (logged). It resets the certificate store's
  flags to 0 (`:14-16`), a defect the ledger lists.
- **Answers:** 200 `{sgid, html}`, where `html` is the partial:
  `x_posts/_x_post.html.erb` (the oEmbed HTML through `sanitize` with
  `blockquote a p br` and `href class cite data-conversation`, or a link
  when it is empty) and `youtube_videos/_youtube_video.html.erb` (the
  wrapper and the `/embed/<id>` iframe); failure 422 `{error}`.
- **Tables:** `x_posts` and `youtube_videos`, unique on `url`
  (`db/structure.sql:116-119`).

## App-developer API
App code (prose-swift), with Vapor's `Client` (`req.client`), which the
port already uses through CumulusMail:
```swift
@Model("x_posts") struct XPost { var url: String; var embedHTML: String?; var authorName: String?; … }
@Model("youtube_videos") struct YouTubeVideo { var url: String; var videoID: String; var title: String?; … }

static let adminXPosts = Resources(in: admin, create: Admin.XPostsController.create)
static let adminYouTubeVideos = Resources(in: admin, create: Admin.YouTubeVideosController.create)

func create(_ req: Request) async throws -> FormOutcome {
    guard let video = try await YouTubeVideo.findOrCreate(from: try req.form(EmbedRequest.self).url,
                                                           client: req.client, on: req.db)
    else { return .invalid(…, json: ["error": "Could not process YouTube URL"]) }
    return .redirect(to: Routes.adminPosts.path(), json: Embedded(html: render(YouTubeVideoEmbed(video))))
}
```

## Rails analogue / deliberate divergence
`OembedAttachable` plus two controllers. Divergences, and why the ledger's
dependencies on 12 and 16 are not needed:
- **No sgid.** Until #255 there is no Action Text: the body is sanitized
  HTML in a textarea, so the answer is `{html}` and the client inserts the
  HTML at the cursor. That HTML (`div`, `blockquote.twitter-tweet`, `p`,
  `a`, the YouTube iframe) already survives `HTMLSanitizer.post`
  (`SanitizerAllowlist.swift:30-34`, the `.youTube` embed), so draft 16 is
  not needed here. #255 decides how Lexxy stores them (with 16).
- **JSON** goes through `FormOutcome`'s `json:` twin (ADR 0063 decision 6)
  and the request is URL-encoded (`url=…`), as the port's autosave does,
  so draft 12 is not needed.
- **TLS:** default certificate verification. Prose's flag reset is not
  ported (a ledger-listed defect the owner decided to fix, owner
  decision 2, 2026-12-15).

## Acceptance Criteria
- [ ] `XPost` and `YouTubeVideo` models with unique `url` indexes; the URL
      normalization and video-id extraction match Prose for every shape in
      `youtube_video.rb:27-41` and `x_post.rb:6-8`. Table tests.
- [ ] Posting a valid URL fetches oEmbed once and stores the record; posting
      the same video in another URL shape finds the stored record and makes
      no request. Tests with the HTTP client stubbed at the app's seam (the
      real driver stays unmocked).
- [ ] Only the two provider endpoints are ever requested, with the user's
      URL percent-encoded in the query: no request goes to a host taken from
      input (no SSRF). The fetch has a timeout (5 s), and a timeout, non-200
      or bad JSON stores the record with empty fields, as Prose's `{}` does;
      the X answer then falls back to a plain link. Tests.
- [ ] TLS certificates are verified (no custom trust settings). Code review.
- [ ] The answer's HTML for X keeps only `blockquote a p br` with `href
      class cite`; a `<script>` or `onclick` in the oEmbed HTML is not in
      the answer nor in the saved body. Test.
- [ ] An invalid YouTube URL and an unusable X URL answer 422 `{error}`.
      Signed out redirects; no form token is refused. Tests.
- [ ] `paste_embed_controller.js` ports to the textarea: a matching paste
      inserts the HTML at the cursor and fires `input` so autosave runs.
      Manual check, recorded in the PR, for both providers.
- [ ] A saved post with both embeds renders the iframe and the tweet widget
      on the public page. Test (HTML) plus manual check.

## Tests
prose-swift `AppTests` against a real Mongo; the oEmbed HTTP call behind a
small protocol the test replaces (the database is never mocked).

## Out of scope
- Inserting embeds into Lexxy as attachments (#255).
- Other oEmbed providers: Prose has two.
- Refreshing stored oEmbed data.
