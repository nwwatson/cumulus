---
title: "Port: the MCP endpoint — stateless Streamable HTTP at /mcp with Prose's 14 tools, on the API's bearer tokens"
labels: [complexity:high, area:port, kind:feature]
depends_on: [35-port-api-tokens-admin, 36-port-rest-api-v1, 23-port-featured-image-upload-and-variants, 57-port-writers-edit-only-their-own-posts]
---
## Milestone & why now
M5, track E, kept (owner decision 1, 2026-12-15). Prose's last commit
before the survey (`c176ff7`) was making this endpoint work with Claude
Desktop (through `mcp-remote`) and Claude Code. prose-swift has nothing
for it.

Prose's behaviour:
- **Route:** `match "mcp", via: [get, post, delete]` (`routes.rb:3`).
- **Controller** (`mcp/sessions_controller.rb`): the same 60/min rate
  limit and bearer tokens as the API (`:4-6`); a token failure answers
  401 with a JSON-RPC error, code `-32001`, `id: null` (`:61-63`). The
  `mcp` gem 1.5.1 (`Gemfile.lock:207`) runs `StreamableHTTPTransport` in
  stateless, JSON-response mode (`:34-43`): no session id, no GET event
  stream (405), 202 for notifications, a JSON-RPC parse error (400) for
  bad JSON, `Accept`, `Content-Type` and `MCP-Protocol-Version` checked,
  bodies up to 16 MiB for base64 uploads (`:12-14`). The server is
  `name: "prose"`, `title: "Prose Blog"`, `version: "1.0.0"`, with
  Prose's `instructions` string, and the token's user in the context
  (`:45-58`).
- **Tools** (`services/mcp/tool_registry.rb`, 14): `list_posts`,
  `get_post`, `create_post`, `update_post`, `delete_post`,
  `publish_post`, `schedule_post`, `unpublish_post`, `get_site_info`,
  `upload_asset`, `set_featured_image`, `list_categories`, `list_tags`,
  `create_tag`. Each has a JSON schema and annotations
  (`tools/*.rb`). Results are one text content block holding JSON;
  failures set `isError` with `{"error": …}` (`tools/base.rb:16-22`).
  They share `ContentLookup` and `PostSerializer` with draft 36.
- Small differences from the API, ported as they are: `list_posts`
  returns `total`, `page`, `per_page` in the body and ignores an unknown
  category (`list_posts.rb:25-28,44-49`); `create_post` ignores an
  unknown category (`create_post.rb:38`); `upload_asset` adds a Markdown
  image snippet (`upload_asset.rb:26`).

**The Swift SDK, checked on 2026-12-15** with `gh repo view` and `gh api`:
`modelcontextprotocol/swift-sdk` exists ("The official Swift SDK …
maintained in collaboration with Apple"), not archived, 1,605 stars.
Its latest release is **1.0.0-rc.2, published 2026-12-15**. At that tag
it has `StatelessHTTPServerTransport`
(`Sources/MCP/Base/Transports/HTTPServer/StatelessHTTPServerTransport.swift`),
which is framework-agnostic: the app converts its request into the
SDK's `HTTPRequest` (method, headers, body) and returns its
`HTTPResponse` (status, headers, `.data` or an SSE `.stream`). Tool
handlers see the `httpRequest` in their context (`HandlerContext.swift:76-78`).
It depends on swift-system, swift-log, swift-nio, swift-crypto
(`4.0.0..<6.0.0`) and Yams, and needs swift-tools 6.2.3; prose-swift
resolves swift-crypto 4.5.2 and builds on `swift:6.2-noble`. Not yet
known: whether rc.2's stateless mode answers the protocol versions
`mcp-remote` and Claude Code send today, and how it behaves inside a
Vapor handler. So the first criterion is a spike.

## App-developer API
App code, assuming the spike picks the SDK:
```swift
// One server and transport for the app; each POST is handed through.
Group(formToken: .skip, filters: [RateLimit(60, per: .minute), RequireApiToken(onFailure: .jsonRPC(-32001))]) {
    Match("mcp", [.get, .post, .delete], McpController.handle)   // shape per draft 12 / the routing API
}

func handle(_ req: Request) async throws -> Response {
    let reply = await mcp.transport.handleRequest(HTTPRequest(vapor: req))
    return Response(mcp: reply)
}
```

## Rails analogue / deliberate divergence
The `mcp` gem's server and transport. If the spike rejects the SDK, the
port hand-writes the JSON-RPC subset Prose uses (`initialize`,
`notifications/initialized`, `ping`, `tools/list`, `tools/call`) over
draft 12's JSON. The tools themselves call the same Swift functions as
draft 36, so a tool and its API action cannot drift.

## Acceptance Criteria
- [ ] **Spike first**, recorded in this issue before other work: build
      prose-swift with swift-sdk 1.0.0-rc.2 (or later) in the
      `swift:6.2-noble` image, serve one tool from a Vapor handler, and
      connect both Claude Code (`--transport http`) and `mcp-remote`.
      Record the protocol versions seen, the result, and the choice: SDK
      (a prose-swift dependency, pinned exactly, with its reason in
      `Package.swift`) or the hand-written subset. An RC dependency is
      named as a risk in the PR.
- [ ] All 14 tools are listed with Prose's names, descriptions, input
      schemas and annotations. Golden test on `tools/list` output.
- [ ] Each tool's success and failure output matches Prose's JSON. One
      test per tool, through HTTP, against a real Mongo.
- [ ] Missing, unknown or revoked tokens get 401 with the `-32001`
      JSON-RPC body; the 61st request in a minute gets 429. Tests.
- [ ] Notifications get 202, GET gets 405, malformed JSON gets a 400
      parse error, a wrong `Content-Type` or `Accept` is refused. Tests.
- [ ] A 12 MiB base64 `upload_asset` succeeds; a body over 16 MiB is
      refused before it is buffered in full. Tests.
- [ ] Writes go through the same code as draft 36: post bodies are
      sanitized, publishing enqueues the new-post mail once, and a
      writer's token has the same post powers as in the admin: every
      post lookup goes through draft 57's `Post.editable(by:)`, so a
      writer's tool call on another writer's post is a tool error (owner,
      2026-12-15). Tests.
- [ ] Tool exceptions are logged with the tool name only, never the
      arguments (they carry post bodies and file data). Test.
- [ ] The README of prose-swift documents the Claude Code command and
      the `mcp-remote` config, as Prose's #253 did.

## Tests
prose-swift `AppTests` against a real Mongo, calling `/mcp` over HTTP
with JSON-RPC bodies.

## Out of scope
- Sessions, the GET event stream, resources, prompts, OAuth: Prose
  serves none.
- Tools beyond Prose's 14.
