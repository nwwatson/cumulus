# Issue #464: Port: the MCP endpoint — stateless Streamable HTTP at /mcp with Prose's 14 tools, on the API's bearer tokens

Planned 2026-12-17 against cumulus `origin/master` bfdce6d, prose-swift
`origin/master` 85ae266 (after #466 merged), prose-rails c176ff7
(`~/Projects/full-stack-vapor/prose-rails`), the `mcp` gem 1.5.1 as
installed for the local Ruby, and `modelcontextprotocol/swift-sdk` at tag
`1.0.0`.

## Understanding

prose-swift gets `POST`, `GET` and `DELETE /mcp`: a stateless MCP endpoint
answering plain JSON, behind the API's bearer tokens and a 60-a-minute
limit named `mcp`, serving Prose's 14 tools. The tools reuse #463's code
(`Post.Changes` and `apply`, `PostJSON`, `PostMarkdown`,
`ApiV1.findPost`, `Post.editable(by:)`), so a tool and its API action
cannot drift. The work lives in prose-swift (worktree `../prose-swift-464`
off 85ae266). The cumulus PR is a ledger PR: this plan, the #464 tick in
`docs/issues/m5/README.md`, `Closes #464`.

**Owner decision, 2026-12-17: G1 (A).** The 401 for a refused token is the
API's `{"error": "Invalid API token"}`; criterion 4 is amended on the issue.
(Original note: one criterion cannot be met with the accepted API, gap G1
below.)
The issue asks for a 401 whose body is JSON-RPC (`{"jsonrpc":"2.0",
"error":{"code":-32001,"message":…},"id":null}`). In Cumulus a
`BeforeFilter` can only throw, and a thrown error is answered either as
`{"error": "<reason>"}` (inside `Group(errors: .json)`) or as Vapor's
`{"error": true, "reason": …}` / the HTML page (outside it). Checking the
token in the action instead would collect up to 16 MiB from an anonymous
client first, which ADR 0070 decision 10 and its threat table rule out.
ADR 0070's own sketch for this route uses plain `RequireAPIToken()` under
`errors: .json`, which yields `{"error": …}`, so the issue's criterion and
the ADR's sketch disagree.

### What was verified, and where the issue's text is stale

- **The SDK is no longer a release candidate.** `gh api
  repos/modelcontextprotocol/swift-sdk/releases`: `1.0.0` was published
  2026-12-16 (after `1.0.0-rc.2`, 2026-12-15). The spike pins `exact:
  "1.0.0"`. The "RC dependency" risk becomes "a 1.0.0 one day old".
- **SDK facts read at tag 1.0.0** (source read, not built):
  - `swift-tools-version:6.2.3`; the `swift:6.2-noble` image is 6.2.4.
  - Dependencies: swift-system, swift-log, swift-nio, swift-crypto
    `4.0.0..<6.0.0`, Yams `from: 6.0.0`, swift-docc-plugin. prose-swift
    already resolves swift-system 1.8.1, swift-log 1.15.1, swift-nio
    2.103.0 and swift-crypto 4.5.2. **New in the graph: Yams and
    swift-docc-plugin** (and what the plugin pulls in). The `MCP` target
    links Yams.
  - `StatelessHTTPServerTransport` is an actor. `handleRequest(_:)` takes
    the SDK's `HTTPRequest` (method, headers, `body: Data?`, so the body
    is buffered whole by the caller) and returns `HTTPResponse` (JSON
    data, or an SSE stream only when a handler sends notifications).
  - POST only: every other method is 405 with `Allow: POST`. **Prose
    answers `DELETE /mcp` 200 `{"success":true}`**; the SDK would not.
  - Default validators are `OriginValidator.localhost()`,
    `AcceptHeaderValidator(mode: .requiresJSON)`, `ContentTypeValidator()`,
    `ProtocolVersionValidator()`. The origin validator must be left out
    for a public site (`validators:` is an init parameter).
  - Versions: handshake `2025-11-25`, `2025-06-18`, `2025-03-26`,
    `2024-11-05`; stateless `2026-07-28` (which needs `Mcp-Method` /
    `Mcp-Name` headers and `_meta`).
  - **One `Server` and one transport for the app; requests are handed to
    the server over an `AsyncThrowingStream`, so a tool handler runs on
    the server's task, not on the Vapor request's task.** Cumulus's
    `RequestLocal`s (`Current.user`) are task-local and are not bound
    there; reading one is a `fatalError`. A handler sees only
    `context.httpRequest` (the SDK's type), not the Vapor `Request`.
- **The gem's observable behaviour, run locally.** Prose's 14 tool files
  load against the installed `mcp` 1.5.1 with no Rails (oracle script in
  Test Strategy). Results that the issue does not state:

  | Request | Answer |
  |---|---|
  | `initialize`, `protocolVersion` one of the four handshake versions | 200, that version echoed |
  | `initialize`, any other version (`2026-07-28`, `1999-01-01`) | 200, `2025-11-25` |
  | `initialize` result | `capabilities` `{tools:{listChanged:true}, prompts:{listChanged:true}, resources:{listChanged:true}, logging:{}}`; `serverInfo` `{name:"prose", title:"Prose Blog", version:"1.0.0"}`; `instructions`. `title` is left out at `2025-03-26` and older; `instructions` at `2024-11-05` |
  | a notification (no `id`), a JSON-RPC response, a request with `id: null` | 202, empty body, no `Content-Type` |
  | `ping` | 200 `{"jsonrpc":"2.0","id":…,"result":{}}`; a string id is echoed as a string |
  | `GET` | 405 `{"jsonrpc":"2.0","id":null,"error":{"code":-32600,"message":"Method not allowed"}}` |
  | `DELETE` | 200 `{"success":true}` |
  | malformed or empty body | 400, `-32700`, `"Parse error: Invalid JSON"` |
  | a JSON array | 400, `-32600`, `"Invalid Request: JSON-RPC body must be a single request object"` |
  | no `"jsonrpc":"2.0"` | 200, `-32600`, `"Invalid Request"` |
  | `Content-Type` not `application/json` (parameters allowed) | 415, `-32600`, `"Unsupported Media Type: Content-Type must be application/json"` |
  | `Accept` missing, or without `application/json` and without `*/*` | 406, `-32600`, `"Not Acceptable: Accept header must include application/json"`. `application/json` alone passes; `text/event-stream` alone does not |
  | `MCP-Protocol-Version: 1999-01-01` on a non-`initialize` POST | 400, `-32022`, `"Unsupported protocol version"`, `data: {supported: […], requested: …}` |
  | `MCP-Protocol-Version: 2026-07-28` on a POST without `Mcp-Method` | 400, `-32020` (the gem's 2026-07-28 path) |
  | unknown method | 200, `-32601`, `"Method not found"` |
  | `tools/call`, unknown tool | 200, JSON-RPC error `-32602`, `data: "Tool not found: nope"` |
  | `tools/call`, a required argument missing | 200, a tool result with `isError: true`, text `Missing required arguments: identifier` (plain text, not JSON) |
  | `tools/call`, wrong type, bad enum, `per_page: 51` | 200, `isError: true`, text `Invalid arguments: value at \`/identifier\` is not a string` and the like |
  | a body over 16 MiB | 413, `-32600` |

  `tools/list` at this version: every `inputSchema` has `"$schema":
  "https://json-schema.org/draft/2020-12/schema"` and `"type":"object"`.
  A tool that declares annotations lists all four hints with the gem's
  defaults (`destructiveHint`, `idempotentHint: false`, `openWorldHint:
  true`, `readOnlyHint`); the seven tools that declare none
  (`update_post`, `publish_post`, `schedule_post`, `unpublish_post`,
  `upload_asset`, `set_featured_image`, `create_tag`) have no
  `annotations` key.
- **Prose's tools do not scope by user** (`Mcp::ContentLookup#find_post`
  is `Post.find`). The issue's owner decision (2026-12-15) overrides that:
  every lookup and count goes through `Post.editable(by:)`.
- **Routing needs no gap for GET and DELETE.** `Resource("mcp", create:,
  show:, destroy:)` registers `POST`, `GET` and `DELETE /mcp`, and
  `Resource.acceptingBody(upTo:)` defers the body on the POST only
  (`Sources/CumulusCore/Routing/Resource.swift:151-196`). ADR 0070's
  sketch shows `PostRoute` and POST only; `Resource` is the same accepted
  API (ADR 0070 decision 10 names it) and is what Prose's three-method
  route needs.
- **202 with no body is expressible**: `JSONResponse.status` is a public
  `var`, so `var answer = JSONResponse<Never>.noContent; answer.status =
  .accepted` (`Sources/CumulusCore/JSON/JSONResponse.swift:55-58,105-111`).
- `app/helpers/JSONValue.swift` already exists in prose-swift, written
  with this issue in mind: one-pass parse with a depth limit, whole
  numbers encoded without a fraction.

### Interpretations this plan is written against (flag any you disagree with)

1. **Expected spike outcome: the hand-written subset.** See step 1 for
   the criteria; the plan describes both branches.
2. **Scoping** follows the owner decision, not Prose: `get_site_info`,
   `list_categories`, `list_tags` and `list_posts` count and list only
   `Post.editable(by:)`.
3. **`update_post` with an unknown `category` clears the category**, as
   Prose does (`attrs[:category] = find_category(…)` is `nil`). The issue
   names only `list_posts` and `create_post` as ignoring one.
4. **`upload_asset` and `set_featured_image` take images only** (JPEG,
   PNG, GIF, WebP), as #463's `POST /api/v1/assets` does; Cumulus storage
   stores nothing else publicly. Prose's description says "image, audio,
   video" and is kept verbatim (criterion 2 asks for Prose's
   descriptions). `content_type` is accepted and ignored: the type is
   sniffed. A refused file is a tool error with the storage message; in
   Prose `set_featured_image` would attach anything.
5. **Descriptions say "numeric ID"**; ids are 24-hex `ObjectID`s.
   Verbatim again; the README says what an id looks like.
6. **Unknown arguments are ignored.** In Prose an extra argument to a
   tool without `**params` is a Ruby `ArgumentError`, answered `-32603`.
   Not ported.
7. **`initialize` advertises `{"tools": {"listChanged": false}}` only**
   in the hand-written branch. The gem's defaults advertise prompts,
   resources and logging, which Prose does not serve (issue, Out of
   scope). `prompts/list` and `resources/list` are then `-32601`.
8. **`2026-07-28` is not served** in the hand-written branch: a POST
   whose `MCP-Protocol-Version` is not one of the four handshake versions
   is 400 `-32022` with `data.supported` listing the four; `initialize`
   asking for it negotiates `2025-11-25`, as the gem does. The spike must
   show both clients work with that.
9. **429 and 413 bodies are `{"error": …}`**, the group's
   `errors: .json`; Prose's 429 is empty and its 413 is JSON-RPC. The
   criteria name only the statuses.
10. **The logged line for a failed tool** is the tool's name and the
    error's type name, never its description (a `DecodingError` or a
    validation message can quote input). Prose logs the message.

## Milestone

M5 (track E, integrations; ledger row "#464 (37)", wave 5). The Prose
need: Prose serves `/mcp` to Claude Code and to Claude Desktop through
`mcp-remote` (its last commit, c176ff7, #253), and prose-swift serves
nothing there.

## ADR Coverage

- **Covered.** ADR 0070: decision 1 (`JSONResponse`), 2 (`any
  WriteResponse`), 4 (`Group(errors: .json)`), 5 (bearer filter is app
  code), 6 (`RateLimit(60, per: .seconds(60), name: "mcp")`), 10
  (`.acceptingBody(upTo: "16mb")`, body after the filters). ADR 0081 (the
  `body: 16mb` and `errors: .json` route-table marks; no `_method` on an
  `acceptingBody` resource). ADR 0075 decision 9 (Markdown bodies through
  the model's `apply` and `HTMLSanitizer.post`; #463 already settled that
  `content_html` is the stored body). ADR 0090
  (`app.cumulus.rateLimits.reset(named:)` and `at(_:perform:)`). ADR 0069
  (`req.attachments.store(_:filename:accepting:)`, `purge`). The JSON-RPC
  layer and the tools are app code; an SDK would be a prose-swift
  dependency, which the issue allows and which adds nothing to cumulus's
  graph.
- **NOT covered: the 401's JSON-RPC body (gap G1). Needs `/design-api`,
  or an owner decision to drop the body shape.** No accepted ADR lets a
  filter's refusal carry a JSON body of the app's shape.
- No other new app-developer-facing API.

## Framework gaps

### G1 (blocks criterion 4's body shape). A thrown refusal cannot carry its own JSON body

- **Where:** `Sources/CumulusCore/Routing/BeforeFilter.swift:35-38` (a
  filter returns nothing and can only throw);
  `Sources/CumulusCore/JSON/JSONErrors.swift:93-112` (inside
  `errors: .json` every `AbortError` is `{"error": reason}`);
  `Sources/CumulusCore/ErrorPages/ErrorPages.swift:60-75` (outside it,
  Vapor's body or the HTML page).
- **Why the action cannot do it:** on an `acceptingBody` route the body
  is collected after the filters and before the action
  (`Cumulus+Routes.swift:225-226`). A token check in the action runs after
  an anonymous client's 16 MiB is in memory. ADR 0070's threat table:
  "body collected only after `RateLimit` and the token check".
- **Two ways out; the owner picks:**
  - **(A) Drop the shape.** `/mcp` uses the API's `RequireApiToken`
    unchanged; a refused token is 401 `{"error": "Invalid API token"}`.
    This is ADR 0070's sketch as written. No framework work. Criterion 4
    is amended on the issue. Clients read the status, not the body:
    `mcp-remote` starts OAuth discovery on any 401, and Prose's own guide
    says so (`docs/mcp_setup.md`, Troubleshooting).
  - **(B) File a cumulus issue (`kind:gap`, `needs-adr`), run
    `/design-api`, land the ADR and the implementation, then port.** One
    proposed spelling for the ADR to judge, not decided here: a throwable
    JSON answer honoured by `Group(errors: .json)`,
    `throw JSONRefusal(.unauthorized, McpError(code: -32001, message: …))`,
    with `RequireApiToken` taking the body's shape as an init parameter.
- **Decided: (A)** (owner, 2026-12-17). This plan's recommendation was (A), on the "more magic than it's
  worth" rule: the only consumer is one 401 body no client reads. It is
  not this plan's decision. Steps 5 and 9 name the one filter line and the
  one assertion that differ.

### Not gaps (checked, and why)

- **GET and DELETE at `/mcp`:** `Resource` (above).
- **202 with an empty body:** `JSONResponse<Never>.noContent` with
  `status = .accepted`.
- **A featured image from bytes:** `AttachmentStore.attach` takes an
  `UploadedFile` only (`Sources/CumulusData/AttachmentStore+Attach.swift:37`),
  but `store(_:filename:accepting:)` and `purge(_:)` are public, and
  `attach`'s protocol is five lines of app code (step 7).
- **Running a tool outside a request (SDK branch only):**
  `RequestScope.run` is public
  (`Sources/CumulusCore/Routing/RequestScope.swift:22`).
- **Rate-limit tests:** ADR 0090 landed (#567).

## Files to Touch

### cumulus (ledger PR, branch `automated/issue-464-mcp-456fab`)

- `docs/plans/issue-464.md` — this plan.
- `docs/issues/m5/README.md` — tick `- [ ] #464 (37-port-mcp-endpoint)`
  (line 519) with the prose-swift PR number; add a box for any follow-up
  filed (G1's issue if the owner picks B; the 2026-07-28 follow-up of
  Non-Goals if the spike shows a client asking for it).
- `.claude/agent-memory/issue-planner/` — the planner's notes (already
  written; stage the explicit paths).
- If the owner picks G1 (B): a separate cumulus issue, ADR and PR, not
  this one.

### prose-swift (worktree `../prose-swift-464`, branch `issue-464-mcp`)

New, both branches:

- `app/config/mcp_routes.swift` — `Routes.mcp` (the `Resource`) and
  `Routes.mcpGroup` (the rate limit, the token filter, `formToken: .skip`,
  `errors: .json`).
- `app/controllers/mcp/McpController.swift` — `create` (POST), `show`
  (GET, the 405) and `destroy` (DELETE, `{"success":true}`).
- `app/services/mcp/McpTools.swift` — the registry: 14 definitions in
  Prose's order, each a name, description, input schema, optional
  annotations.
- `app/services/mcp/McpTool+Posts.swift`,
  `app/services/mcp/McpTool+Site.swift`,
  `app/services/mcp/McpTool+Assets.swift` — the 14 handlers (8, 4, 2).
- `app/services/mcp/McpToolResult.swift` — `success(payload)` and
  `failure(message)`: one text content block holding JSON, `isError` on
  failure (Rails `tools/base.rb:16-22`).
- `Tests/AppTests/Support/McpTestSupport.swift` — the harness.
- `Tests/AppTests/McpTransportTests.swift`, `McpToolsListTests.swift`,
  `McpPostToolsTests.swift`, `McpSiteToolsTests.swift`,
  `McpAssetToolsTests.swift`, `McpOwnershipTests.swift`,
  `McpRateLimitTests.swift`, `McpLoggingTests.swift`.
- `Tests/AppTests/Fixtures/mcp/tools-list.json` — the golden.
- `Tests/AppTests/Fixtures/mcp/oracle.rb` and `README.md` — the script
  that made the golden from Prose's files and the gem, and how to run it.
- `Tests/AppTests/Fixtures/mcp/clients/*.json` — the request sequences
  the spike recorded from Claude Code and `mcp-remote` (headers without
  `Authorization`, bodies), replayed by a test.

New, hand-written branch only:

- `app/services/mcp/JSONRPC.swift` — reading one message from a
  `JSONValue` (request, notification, response, invalid), and the
  `Encodable` reply and error types.
- `app/services/mcp/McpServer.swift` — dispatch of `initialize`, `ping`,
  `tools/list`, `tools/call`, the notification path, version negotiation.
- `app/services/mcp/McpSchema.swift` — the schema subset the 14 tools use
  (object with `properties` and `required`; `string`, `integer`,
  `boolean`, array of `string`; `enum`, `minimum`, `maximum`), its JSON
  form and its argument check with the gem's messages.

New, SDK branch only:

- `app/services/mcp/McpSDK.swift` — the `Server`, the transport, its
  start and stop on the app's lifecycle, and the `HTTPRequest` /
  `HTTPResponse` conversion.

Changed:

- `app/config/routes.swift` — list `mcpGroup` in `body`, after `api`.
  **Shared file**: #466 just added lines here; other open ports
  (`../prose-swift-465`) edit it too. Add one line, rebase before pushing.
- `app/controllers/api/ApiPostsController.swift`,
  `ApiTagsController.swift`, `ApiCategoriesController.swift`,
  `ApiSiteController.swift`, `ApiAssetsController.swift` — move each
  action's work into a static function the tool also calls (new file
  `app/controllers/api/ApiV1+Operations.swift`); the actions keep their
  signatures and answers.
- `app/filters/RequireApiToken.swift` — unchanged under G1 (A); under (B)
  an init parameter for the refusal's body.
- `README.md` — a new `## MCP` section after `## API`. **Shared file**
  (#466 added 46 lines).
- `Tests/AppTests/AdminPostsTests.swift` — `onlyThePostsRoutesWrite`
  lists every non-GET route exactly: add `"POST /mcp"` and `"DELETE
  /mcp"` where registration order puts them. **Shared pin**: every port
  that adds a write route edits this list (#466 added two entries).
  Grep `routeTable` in `Tests/AppTests` for any other exact list
  (`AdminPagesTests.swift:644`).
- `Package.swift`, `Package.resolved` — SDK branch only: `.package(url:
  "https://github.com/modelcontextprotocol/swift-sdk.git", exact:
  "1.0.0")` with its reason in a comment, product `MCP` on `App`.

**Not touched, though other ports edit them:** `app/config/configure.swift`
(the model list gained `Chat.self, Message.self` in #466; MCP adds no
model, job or setting), `app/config/seeds.swift` and
`Tests/AppTests/SeedsTests.swift` (the counts line `[14, 4, 9, 7, 2, 1, 2,
0, 3]` and the lines #466 changed; MCP seeds nothing),
`Tests/AppTests/Support/TestServices.swift`.

## Order of Operations

0. **Bases and the G1 question.**
   - cumulus: `git fetch origin && git rebase origin/master` in this
     worktree (planned at 0b64cac; master is bfdce6d, docs only).
   - The main `../cumulus` checkout is what prose-swift builds against:
     check it is on `origin/master` (`git -C ../cumulus status`, `git
     diff origin/master -- Sources`). Do not switch its branch without
     asking; another session may hold it.
   - `git -C ../prose-swift fetch origin && git -C ../prose-swift worktree
     add ../prose-swift-464 -b issue-464-mcp origin/master` (85ae266 or
     later).
   - Mongo: `docker run -d --name mongo-464 --memory 4g -p
     127.0.0.1:27464:27017 mongo:8`; every test and gate run sets
     `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27464/cumulus_test`.
     Remove the container when the PR merges.
   - Post G1's two options on the issue and wait for the owner's answer.
     Steps 1 to 4 and 6 to 8 do not depend on it.

1. **Spike** (criterion 1), on a throwaway branch `spike-464-sdk` in
   `../prose-swift-464`, never merged.
   - Add the SDK at `exact: "1.0.0"`. Serve one tool, `get_site_info`,
     through `StatelessHTTPServerTransport(validators:
     [AcceptHeaderValidator(mode: .requiresJSON), ContentTypeValidator(),
     ProtocolVersionValidator()])` from a `PostRoute("mcp",
     …).acceptingBody(upTo: "16mb")` inside the group of step 5. Log each
     request's method, `MCP-Protocol-Version`, `Accept`, `Content-Type`,
     `Mcp-Method`, and the body's `method` and `params.protocolVersion`.
     Never log `Authorization`.
   - Build on macOS, then in the container: `run-gated.sh 464-spike-linux
     ../cumulus/bin/linux-check --app ../prose-swift-464 -- swift build`
     (one shared Linux slot; expect a long wait). Record resolution
     changes (`git diff Package.resolved`) and the clean build time with
     and without the SDK.
   - Run the app against `mongo-464` (`MONGO_URL`, README § Run), seed,
     make a token.
   - Connect `mcp-remote`, which is a stdio bridge and can be scripted:
     pipe `initialize`, `notifications/initialized`, `tools/list` and a
     `tools/call` as JSON lines into `npx -y mcp-remote
     http://localhost:<port>/mcp --header "Authorization:Bearer <token>"`.
   - Connect Claude Code: `claude mcp add --transport http prose-spike
     http://localhost:<port>/mcp --header "Authorization: Bearer <token>"`,
     `claude mcp list`, one tool call, then `claude mcp remove
     prose-spike`. **This edits the owner's Claude Code configuration:
     ask the owner first, or ask the owner to run these three commands.**
   - Then answer the same two clients from a 60-line hand-written handler
     (`initialize`, `ping`, `tools/list`, one tool, 202 for
     notifications, 400 `-32022` for an unserved version header) and
     record whether both connect and call the tool.
   - **Decision gate.** Pick the SDK only if all of these hold:
     1. it resolves and builds on macOS and in `swift:6.2-noble` with no
        pin of prose-swift's moving backwards;
     2. both clients connect and call the tool through it;
     3. a tool can reach the token's user, the database, the queue and
        the attachment store without a cumulus change and without
        reading an unset `RequestLocal`;
     4. `tools/list` can be made equal to the golden of step 2
        (`$schema`, the four-hint annotations, no `annotations` key on
        seven tools);
     5. the app shuts down cleanly with the server started (the whole
        suite passes; no hang at `asyncShutdown`);
     6. the clean Linux build grows by less than a third.
     Pick the hand-written subset if any fails **and** both clients
     worked against the hand-written handler. If a client needs
     `2026-07-28` and cannot fall back, the SDK is the only branch; if
     neither branch connects both clients, stop and report.
   - **Expected: the hand-written subset**, on criteria 3 and 4 and on
     cost. Handlers run off the request's task, so `Current.user` is
     unset there and each tool would re-enter `RequestScope.run`, reload
     the user from a header the adapter adds, and take the app's
     database rather than `req.db`; that is a second path beside #463's
     actions, which the issue wants to avoid. The gem's wire behaviour
     (the table in Understanding) is cheap to match by hand and differs
     from the SDK's in several places (DELETE, argument errors,
     annotations). The subset is five methods. The SDK's gain is
     `2026-07-28`, which Prose's clients negotiate away today if the
     spike confirms it.
   - Record on the issue, as one comment: SDK version, build results and
     times on both platforms, each client's version and the protocol
     versions and headers it sent, the result of each of the six
     criteria, the choice. Save the recorded sequences for
     `Fixtures/mcp/clients/`. Delete the spike branch.

2. **The oracle and the golden.** Commit `Fixtures/mcp/oracle.rb` (Test
   Strategy) and its `tools/list` output, pretty-printed with sorted
   keys, as `tools-list.json`. In the hand-written branch the golden is
   the gem's output unchanged.

3. **Shared operations.** Move the work of #463's actions into static
   functions in `ApiV1+Operations.swift`: create, update, destroy,
   publish, schedule, unpublish (each with its mail and webhook calls, in
   today's order), the posts listing query, the categories, tags and site
   payloads, tag find-or-create, the base64 asset store. Verify: the
   existing `ApiV1*` suites pass unchanged.

4. **Protocol layer** (hand-written branch): `JSONRPC.swift`,
   `McpSchema.swift`, `McpServer.swift`, `McpToolResult.swift`, built
   test-first against the table in Understanding. No routes yet; unit
   tests need no Mongo.
   (SDK branch: `McpSDK.swift`, started in `configureServices` through a
   lifecycle handler and stopped on shutdown.)

5. **Routes and controller.**
   ```swift
   static let mcp = Resource(
       "mcp", create: McpController.create, show: McpController.show, destroy: McpController.destroy
   ).acceptingBody(upTo: "16mb")

   static var mcpGroup: some RouteContent {
       Group(
           before: RateLimit(60, per: .seconds(60), name: "mcp"), RequireApiToken(),
           formToken: .skip, errors: .json
       ) { mcp }
   }
   ```
   `create` reads `req.body.data` itself (never `req.json`, whose errors
   are `{"error": …}`), in this order: `Accept` (406), `Content-Type`
   (415), parse (400 `-32700`; not an object, 400 `-32600`), the version
   header on anything but `initialize` (400 `-32022`), then notification
   or response (202) or dispatch (200). `show` answers the 405 body;
   `destroy` answers `JSONResponse.ok(["success": true])`. Each returns
   `any WriteResponse` or `any AsyncResponseEncodable` as `Resource`
   declares; keep the controller type internal, not file-private (the
   Swift 6.2 existential hang, cumulus #208).
   (SDK branch: `PostRoute` for the POST, returning a Vapor `Response`
   built from the SDK's; `Resource("mcp", show:, destroy:)` for the other
   two, answered by the app.)
   G1 (B) changes the filter line only.
   Update `onlyThePostsRoutesWrite`. Verify: `App routes` prints `POST
   /mcp … RateLimit, RequireApiToken, formToken: .skip, errors: .json,
   body: 16mb`.

6. **Read tools:** `list_posts`, `get_post`, `get_site_info`,
   `list_categories`, `list_tags`, each with its HTTP test.

7. **Write tools:** `create_post`, `update_post`, `delete_post`,
   `publish_post`, `schedule_post`, `unpublish_post`, `create_tag`,
   `upload_asset`, `set_featured_image`. For the featured image: store
   the bytes, write the field with
   `Post.where(\.id == id).updateAll(.set(\.featuredImage, to: stored))`
   (the field is one of `Post.readonlyFields`; `save` skips it), purge
   the replaced file after the write, purge the new one if the write
   throws.
   In async actions and handlers use plain `catch` and rethrow what is
   not handled; a typed-throws `catch .case` crashes Swift 6.2 release
   builds (`ApiAssetsController.swift:53`).

8. **Logging.** One wrapper round every handler: an error the tool does
   not turn into a `failure` is logged `MCP tool <name> failed:
   <type name>` and answered `-32603`, `data: "Internal error calling
   tool <name>"`, HTTP 200, as the gem does.

9. **Transport, auth, rate-limit and size tests** (Test Strategy), then
   the client-replay test from the spike's recordings.

10. **README** `## MCP`: what the endpoint is, the Claude Code command
    and the `mcp-remote` config (both from Prose's `README.md:89-107`,
    with the no-space `Authorization:${PROSE_AUTH_HEADER}` form and its
    reason), the 14 tools in three groups, that ids are 24 hex digits,
    images only, the 16 MiB limit, the 60 a minute shared across `/mcp`
    (separate from the API's 60), a writer's reach, the 401.

11. **Gates**, each through `run-gated.sh`:
    - `run-gated.sh 464-check bin/check` in `../prose-swift-464`;
    - `run-gated.sh 464-linux ../cumulus/bin/linux-check --app
      ../prose-swift-464` (the single Linux slot);
    - `run-gated.sh 464-demo bin/demo-m1` in `../prose-swift-464`;
    - cumulus: `bin/check` in this worktree (docs-only fast path; say so
      in the PR body).
    State each result in the PR bodies.

12. **PRs.** prose-swift first (body: the spike's choice, the SDK or
    young-1.0.0 risk if taken, G1's outcome, the gate results, the
    interpretations above). After it merges, the cumulus ledger PR: tick
    #464, `Closes #464`.

## Test Strategy

Swift Testing, in prose-swift `AppTests`, through HTTP (`app.testing()`
unless a real socket is named), against `mongo-464`. No mocked driver.
Every Mongo-gated suite is `@Suite("…", .serialized, .enabled("MongoDB
unreachable (CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() },
.testDatabases)`; `TestDatabaseScopingTests.everyMongoSuiteIsScoped` fails
otherwise.

**Harness** (`McpTestSupport`, modelled on `ApiTestSupport`): databases
`prose_swift_mcp_test` and `prose_swift_mcp_rate_limit_test`; `withApp`
does what `ApiTestSupport.withApp` does and calls
`app.cumulus.rateLimits.reset(named: "mcp")`; `call(app, tool, arguments,
token:)` posts a `tools/call` with `Accept: application/json,
text/event-stream` and returns the status, `isError` and the text block
parsed as JSON. A helper called through `rateLimits.at` whose closure
cannot throw is written without `try` (it is an error under
warnings-as-errors in cumulus; a warning here).

**Oracle** (`Fixtures/mcp/oracle.rb`): loads Prose's `tools/base.rb` and
the 14 tool files against the `mcp` gem with a stub `Mcp::ContentLookup`
module, builds `MCP::Server.new(name: "prose", title: "Prose Blog",
version: "1.0.0", instructions: …, tools: …)` and
`StreamableHTTPTransport.new(server, stateless: true,
enable_json_response: true, serve_subscriptions_listen: false,
dns_rebinding_protection: false, max_request_bytes: 16 * 1024 * 1024)`,
and prints `handle_request` for a `Rack::MockRequest.env_for("/mcp", …)`.
Run: `LC_ALL=en_US.UTF-8 ~/.local/share/mise/installs/ruby/4.0.10/bin/ruby
oracle.rb <prose-rails>`. It needs no Rails and no database. It is a
fixture generator, not a test; the README beside it says how the golden
was made and at which gem version.

| Criterion | Suite and cases |
|---|---|
| 1 spike | the issue comment; `McpTransportTests.replaysClaudeCode`, `replaysMcpRemote` replay `Fixtures/mcp/clients/*.json` and expect each recorded status |
| 2 the 14 tools | `McpToolsListTests.matchesTheGolden`: `tools/list` over HTTP equals `tools-list.json` as parsed JSON (order of the `tools` array kept, key order ignored); `namesFitClaudesRules` (`^[a-zA-Z0-9_-]{1,64}$`, `inputSchema.type == "object"`, Rails `sessions_controller_test.rb:93-100`) |
| 3 each tool | `McpPostToolsTests` (8 tools), `McpSiteToolsTests` (4), `McpAssetToolsTests` (2): one success and one failure case per tool, table below |
| 4 auth and limit | `McpTransportTests.refusesWithoutAToken` (no header, unknown, revoked; POST, GET and DELETE; 401; body per G1: `{"error": …}` under (A), `-32001` with `id: null` under (B)); `recordsTheTokensUse`; `sessionCookieIsNotACredential`; `McpRateLimitTests.sixtyAMinute` |
| 5 transport | `McpTransportTests`: `notificationIs202` (empty body), `getIs405`, `deleteIs200`, `malformedJSONIs400` (`-32700`; also the empty body), `arrayIs400`, `wrongContentTypeIs415`, `wrongAcceptIs406` (missing, `text/html`, `text/event-stream` alone; `application/json` alone and `*/*` pass), `unservedVersionHeaderIs400`, `initializeNegotiates` (each of the four echoed; `2026-07-28` and `1999-01-01` give `2025-11-25`; `serverInfo.name == "prose"`; `title` and `instructions` by version), `pingAnswers`, `stringAndNumberIdsAreEchoed`, `unknownMethodIs32601`, `unknownToolIs32602`, `missingAndBadArgumentsAreToolErrors` |
| 6 sizes | `McpAssetToolsTests.twelveMebibytesOfBase64` and `McpTransportTests.overSixteenMebibytes` (below) |
| 7 shared writes and scope | `McpPostToolsTests.bodyIsSanitized`, `publishingMailsOnce`, `sameAnswerAsTheApi`; `McpOwnershipTests` |
| 8 logging | `McpLoggingTests.logsTheToolNameOnly` |
| 9 README | review; no test |

**Per tool** (success; failure). Failure text is the `error` value.

| Tool | Success | Failure |
|---|---|---|
| `list_posts` | `{posts, total, page, per_page}`, newest created first, defaults 1 and 20; filters by `status`, `category`, `tag` (name or slug), `search`; **an unknown category or tag is ignored** | `per_page: 51` is `isError` (plain text, `Invalid arguments: …`) |
| `get_post` | by slug and by id; has `content_html`, `content_plain` | `Post not found: <identifier>` |
| `create_post` | a draft by the token's user with Markdown rendered, category by name, tags found or created; blank `content` leaves the body empty; **unknown category ignored** | `Validation failed: Title can't be blank` (`"Validation failed: "` + the full messages joined by `", "`, Rails `RecordInvalid#message`) |
| `update_post` | only the keys sent change; `tags: []` clears; blank `content` changes nothing; unknown category clears it | not found; a validation failure |
| `delete_post` | `{deleted: true, title}`; the post is gone | not found |
| `publish_post` | `status: "published"`, `published_at` set, no content keys | not found |
| `schedule_post` | `status: "scheduled"` | `Invalid datetime: …` for `"not-a-date"` (pin the prefix; Ruby's tail is `invalid xmlschema format: "not-a-date"`); `Validation failed: Published at must be in the future`; not found |
| `unpublish_post` | `status: "draft"`, `published_at: null` | not found |
| `get_site_info` | `site_name`, `site_description`, `categories`, `tags`, `post_counts` | none in Prose; the writer-scope row below is its second case |
| `list_categories` | `{categories: [{id, name, slug, description, position, post_count}]}` by position | as above |
| `list_tags` | `{tags: [{id, name, slug, post_count}]}` by name | as above |
| `create_tag` | `{id, name, slug, created: true}`, then `created: false` for the same name; the name is trimmed | `Validation failed: Name can't be blank` |
| `upload_asset` | `{url, filename, content_type, byte_size, markdown: "![<filename>](<url>)"}`; the file is stored | bad base64; a file that is not an image; nothing stored |
| `set_featured_image` | the post's JSON plus `featured_image_attached: true`; the replaced file is purged | not found; not an image, the old image kept |

**Named cases.**

- `sameAnswerAsTheApi`: `get_post`'s text block and `GET
  /api/v1/posts/<slug>`'s body are equal as parsed JSON; the same for
  `list_categories` and `GET /api/v1/categories`.
- `bodyIsSanitized`: `create_post` and `update_post` with `content`
  holding `<script>` and an `onerror` attribute store the body
  `HTMLSanitizer.post` gives (compare with `ApiV1PostsTests`' case).
- `publishingMailsOnce`: `publish_post`, `unpublish_post`, `publish_post`
  leaves `app.cumulus.queue.enqueued(SendPostNotificationsJob.self).count
  == 1` (the shape of `ApiV1PublishingTests:37-46`).
- `McpOwnershipTests`: with a writer's token, each of `get_post`,
  `update_post`, `delete_post`, `publish_post`, `schedule_post`,
  `unpublish_post`, `set_featured_image` on another writer's post, by
  slug and by id, is `isError` `Post not found: <identifier>` and changes
  nothing; `list_posts` lists and totals only the writer's posts; **each
  count has a writer row**: `get_site_info.post_counts` and its category
  and tag counts, `list_categories.post_count`, `list_tags.post_count`
  (the #463 review found an unpinned tags count). An admin's token
  reaches all. Before the PR: `grep -n "Post\.where(\|Post\.find(\|Post\.count("
  app/services/mcp app/controllers/mcp app/controllers/api`; the only
  allowed hit is the targeted `updateAll` on a post already found through
  `Post.editable(by:)`.
- `McpRateLimitTests.sixtyAMinute`, on its own database, with `static let
  minute = Date(timeIntervalSince1970: 4_102_444_800)` (2100; ADR 0090's
  sample `1_800_000_000` is 2027-01-15, after which the TTL index removes
  a window mid-test): inside `rateLimits.at(minute + 5)`, 30 POSTs with
  no token (401) and 30 `ping`s with one (200), then the 61st is 429 with
  `Retry-After: 55` with a token and without; a GET and a DELETE are 429
  too; `GET /api/v1/site` is still 200 (a separate counter); at `minute +
  60` a `ping` is 200.
- `twelveMebibytesOfBase64`: a valid JPEG padded with `COM` segments
  (`FF FE`, a two-byte length, up to 65,533 bytes each; no checksum)
  until its base64 text is 12 MiB; `upload_asset` succeeds and
  `byte_size` is the decoded length. Start from `TestImages.jpeg`. If the
  sniffer or the pixel check refuses the padded file, pad a PNG with a
  private ancillary chunk instead (that needs a CRC-32).
- `overSixteenMebibytes`, two cases: (a) in memory, a `Content-Length`
  over 16,777,216 is 413 (`DeferredBody` checks the header before
  reading); (b) on a real socket (`app.testing(method: .running(port:
  0))` and `AsyncHTTPClient`, already a test dependency), a streamed body
  of 17 MiB with no `Content-Length` is 413, and the next request on a
  new connection is 200. The in-memory tester hands every body over
  already collected, so only (b) shows the refusal while streaming. Also
  on the socket: a 17 MiB POST with no token is 401.
- `logsTheToolNameOnly`: with `RecordingLog`
  (`Tests/AppTests/Support/RecordingLog.swift`), a tool made to throw an
  error it does not handle (for example `set_featured_image` after the
  test removes the temporary storage root, so the store fails with an
  `AttachmentError`; use the simplest such seam that needs no test-only
  code in the app) logs a line naming the tool; no logged line holds a
  marker string placed in the arguments (identifier, filename and base64
  data); the answer is `-32603`.

**Existing tests that change, and why that is not a regression:**
`AdminPostsTests.onlyThePostsRoutesWrite` gains two entries because two
write routes exist. Nothing else changes; the `ApiV1*` suites must pass
untouched after step 3, which is the proof the extraction changed no
behaviour. No golden under cumulus changes. No generator changes, so no
`CUMULUS_GENERATOR_BUILD` run.

## Non-Goals

- Sessions, the GET event stream, SSE answers, resources, prompts,
  logging capability, OAuth, the `2026-07-28` stateless revision
  (hand-written branch), JSON-RPC batches. If the spike shows a client
  asking for `2026-07-28` and falling back, file a follow-up; do not
  build it here.
- Tools beyond the 14; `outputSchema` or `structuredContent`.
- A general JSON-RPC or MCP layer in cumulus. One app needs it.
- Designing G1's API here. Under (B) it is its own issue, ADR and PR.
- Changing `RequireApiToken`'s header parsing, the API's answers, or the
  `schedule` same-stored-time hole the #463 review recorded.
- Audio and video uploads; honouring `content_type`.
- Post versions on MCP writes (the API writes none either).
- `TRUSTED_PROXIES` (#477): behind a proxy every `/mcp` client shares one
  counter until it lands. Say so in the README; do not fix it.
- Editing `configure.swift`, the seeds or the seed counts.
- Editing ADR 0070's sketch (`PostRoute`, POST only). Accepted ADRs are
  not edited for sample drift; the PR body records the `Resource` choice.

## Risks

- **G1 undecided** blocks one assertion and one line, not the build; but
  the prose-swift PR cannot merge claiming criterion 4 until the owner
  answers.
- **The spike needs things an unattended run may not have:** the owner's
  Claude Code configuration (consent), Node for `npx mcp-remote`, a
  network fetch of the SDK and of `mcp-remote`, and the single Linux
  slot, which can queue for a long time. If the clients cannot be run,
  stop after recording what was built; do not choose a branch on desk
  research alone.
- **SDK, if chosen:** 1.0.0 is one day old; exact pin; Yams and the docc
  plugin join the graph; `swift-tools-version` 6.2.3 ties the app to
  6.2.3 or later; a shared actor started at boot must stop at shutdown or
  the test process hangs or crashes; a 12 MiB argument is copied several
  times on its way to the handler; DELETE and the argument-error shapes
  differ from Prose's and would be answered by the app or accepted as
  differences.
- **Hand-written, if chosen:** protocol drift is the app's to follow. The
  version list is one constant; the client-replay fixtures are the alarm.
  Clients may start asking for `2026-07-28` first; the `-32022` answer is
  the spec's fallback signal, and the spike must show both clients honour
  it today.
- **Memory:** one 16 MiB body is held as the buffer, the parsed
  `JSONValue` string and the decoded bytes, about 40 MiB for a moment,
  per authenticated request, at most 60 a minute per address.
- **`JSONValue` numbers are `Double`:** an integer check for `page` and
  `per_page` is "no fraction"; ids above 2^53 would not round-trip
  (clients send small integers or strings).
- **The gem's argument-error wording** is json-schema's. Pin the cases
  the oracle prints for the schema features Prose uses; do not chase the
  rest.
- **Shared files** (`routes.swift`, `README.md`,
  `AdminPostsTests.onlyThePostsRoutesWrite`): #465 is open in
  `../prose-swift-465`; rebase on `origin/master` just before pushing and
  rerun the route pin.
- **The main `../cumulus` checkout** may sit on another branch; a build
  against it then tests the wrong framework.
- **Featured image from bytes** repeats `attach`'s store, write, purge
  order by hand; a concurrent admin upload can race it, as it can race
  the admin's own (accepted in #535/#536).

## Complexity Assessment

high — agreed. The tools themselves are medium (14 thin handlers over
#463's code), but the issue also carries a go/no-go spike that needs two
external clients, the owner's consent and the shared Linux slot; a
protocol layer whose behaviour is pinned against a Ruby gem's; a 14-tool
golden; real-socket body tests; a refactor of five merged controllers
that must not move their answers; and an unresolved framework question
(G1) that needs the owner before one criterion can be claimed.

## Appendix: the oracle script

Commit as `Tests/AppTests/Fixtures/mcp/oracle.rb`. `ARGV[0]` is the
prose-rails checkout. It was run for this plan on 2026-12-17 with Ruby
4.0.10 and `mcp` 1.5.1; the table in Understanding is its output.

```ruby
require "mcp"
require "json"
require "rack"
R = ARGV[0]
module Mcp; module ContentLookup; end; module Tools; end; end
load "#{R}/app/services/mcp/tools/base.rb"
NAMES = %w[list_posts get_post create_post update_post delete_post publish_post schedule_post
           unpublish_post get_site_info upload_asset set_featured_image list_categories list_tags create_tag]
NAMES.each { |n| load "#{R}/app/services/mcp/tools/#{n}.rb" }
tools = NAMES.map { |n| Mcp::Tools.const_get(n.split("_").map(&:capitalize).join) }
server = MCP::Server.new(
  name: "prose", title: "Prose Blog", version: "1.0.0",
  instructions: "Manage blog posts, categories, tags, and assets on a Prose blog.",
  tools: tools, server_context: { user: nil })
T = MCP::Server::Transports::StreamableHTTPTransport.new(
  server, stateless: true, enable_json_response: true, serve_subscriptions_listen: false,
  dns_rebinding_protection: false, max_request_bytes: 16 * 1024 * 1024)

def call(method, body, headers = {})
  env = Rack::MockRequest.env_for(
    "/mcp", { method: method, input: body, "CONTENT_TYPE" => "application/json",
              "HTTP_ACCEPT" => "application/json, text/event-stream" }.merge(headers))
  status, head, out = T.handle_request(Rack::Request.new(env))
  [status, head, out.respond_to?(:each) ? out.to_enum(:each).to_a.join : out.to_s]
end

status, _, body = call("POST", { jsonrpc: "2.0", id: 1, method: "tools/list" }.to_json)
abort "tools/list answered #{status}" unless status == 200
puts JSON.pretty_generate(JSON.parse(body)["result"])
```

Other rows of the table come from the same `call`, for example
`call("GET", "")`, `call("POST", "{not json")`, `call("POST", "{}",
"HTTP_ACCEPT" => "text/html")`, and a `tools/call` body with
`params: { name: "get_post", arguments: {} }`. A tool body that needs a
database (anything past argument checking) cannot run here; those
answers come from reading `app/services/mcp/tools/*.rb`.

## Amendment: review fixes (owner, 2026-12-18)

The review of prose-swift#76 (comment 7843531586) found nothing blocking. The owner chose to fix two non-blocking findings before the PRs leave draft:

- **N1, the 12 MiB claim.** `README.md` (`## MCP`) and `app/config/mcp_routes.swift` say a 12 MiB image fits as base64. It does not: 12 MiB encodes to exactly 16,777,216 base64 characters, so the JSON-RPC envelope is over the 16 MiB limit (413). Reword both to the truth: an image up to about 12 MiB of base64 text (about 9 MiB of image bytes) fits; the request body, envelope included, is capped at 16 MiB. Make the size test's name and comment say the same, and add one row pinning that 12 MiB of image bytes, base64-encoded, is a 413.
- **N2, `set_featured_image` and webhooks.** Today it writes `featuredImage` with a targeted `updateAll`, so a published post sends no `post.updated` webhook and keeps its `updatedAt`. Make it change the image the way the admin does: through the post's save path with `updatedAt` bumped and the same webhook emission as the admin's featured-image change (find the admin code and reuse it; do not invent a second emission path). The lookup stays `Post.editable(by:)`. Tests: a published post's image change through MCP emits one `post.updated` and bumps `updatedAt`; a draft's emits none. If #474's federation is not on master, add no federation call (the image is not a federated field).

Gates afterwards: macOS `bin/check`, Linux (through the coordinator's slot; `bin/linux-check` is now `swift:6.4-noble`), `bin/demo-m1`, all on the same head.
