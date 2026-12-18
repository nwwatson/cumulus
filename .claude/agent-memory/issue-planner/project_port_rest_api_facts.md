---
name: port-rest-api-facts
description: Facts found planning #463 (REST API v1 port) that #464 (MCP) and any later JSON, rate-limited or Markdown-writing port reuse — RateLimit has no app-facing test support, which 413s need a real socket, Commonmarker's probed defaults, a local Ruby that runs gems, ADR sample bugs
metadata:
  type: project
---

Found 2026-12-17 planning #463 (cumulus 1e478ea, prose-swift ace1337). Re-check before citing.

- **`RateLimit` cannot be tested from an app.** The clock init and `removeWindows(named:on:)` are
  `package` (`CumulusData/RateLimit.swift:49,136`), `RateLimitWindow` is `package`, CumulusTesting
  has no helper. The in-memory tester has no peer, so every request counts in `<name>:unknown:<window>`:
  a suite on a limit of 60 hits 429 after 60 requests in a minute, whatever the test. The inbox's 300
  hid it. Reported as gap G1 for #463; #464 (limit 60, name `mcp`) needs the same fix.
  **Why:** the issue asked for "a test with an injected clock", which ADR 0070 decision 6 made package-only.
  **How to apply:** for any port behind a `RateLimit`, check whether the gap landed before planning tests;
  count the suite's requests per minute against the limit.
- **Which 413s the in-memory tester shows.** Multipart over an upload route's limit: yes (a
  `Content-Length` check, `Routing/UploadRoute.swift:48-50`). A JSON or URL-encoded body over 1 MiB on
  an upload route: no (`collect(max:)` checks only a streamed body) — use `.running(port: 0)`.
  `req.clientIP` is nil in memory and loopback on a real socket.
- **Multipart or JSON in one action:** `Request.hasMultipartForm` is internal; `req.form` throws
  `FormError.unsupportedContentType` for a JSON body, so try the form and fall back to `req.json`.
- **A local Ruby runs Prose's gems.** `~/.local/share/mise/installs/ruby/4.0.10/bin/ruby` has
  commonmarker 2.10.0 installed (`LC_ALL=en_US.UTF-8`). Probed with `markdown_renderer.rb`'s options:
  Commonmarker's defaults stay on beside the named extensions, so `trusted: true` still has
  `tagfilter` (`<script>`/`<iframe>` become `&lt;script>` text), `table`, `tasklist`, shortcodes,
  heading anchors and `<pre lang="…">`. Raw `<img onerror>`, `javascript:` links and
  `<action-text-attachment>` pass. swift-cmark 0.9.0 ships a `tagfilter` extension and
  `CMARK_OPT_GITHUB_PRE_LANG`.
- **ADR samples to distrust:** ADR 0070's pagination sample `min(max(perPage, 1), 50)` gives 1 for
  `per_page=0` (Rails: 20); ADR 0075 decision 9 names swift-markdown, which prose-swift does not link
  (it uses cmark-gfm); the issue's `.minute` is `.seconds(60)`.
- **Rails facts issue bodies flatten:** `Hash#to_query` sorts pagination link parameters (compare as a
  set); `post_params` permits `:slug`; tags are assigned after `save!`; only the admin controller
  writes post versions; `after_initialize` gives an API-created post the default mailing lists;
  webhooks and federation are model callbacks, so API writes fire them.
- **Exact-list pins a new write or upload route moves in prose-swift:**
  `AdminPostsTests.onlyThePostsRoutesWrite` and `AdminPostsFeaturedImageTests.routeTableShowsTheUploadLimit`.
- The shared `../cumulus` checkout may sit on another branch (`m6-guides-milestone`); diff its
  `Sources/` against `origin/master` before trusting it.

Related: [[cumulus-port-activitypub-facts]], [[cumulus-multipart-and-body-stream-facts]],
[[cumulus-port-upload-form-facts]], [[cumulus-response-header-gap]].
