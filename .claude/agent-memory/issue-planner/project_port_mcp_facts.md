---
name: port-mcp-facts
description: Facts found planning #464 (MCP endpoint port) that any later JSON-RPC, SDK-dependency or filter-refusal plan reuses - a filter's refusal cannot carry its own JSON body, the mcp gem runs standalone as a wire oracle, swift-sdk 1.0.0 shape, Resource gives GET/POST/DELETE at one path
metadata:
  type: project
---

Found 2026-12-17 planning #464 (cumulus bfdce6d, prose-swift 85ae266). Re-check before citing.

- **A thrown refusal cannot carry an app-shaped JSON body.** A `BeforeFilter` only throws; inside
  `Group(errors: .json)` every `AbortError` is `{"error": reason}`, outside it Vapor's body or the
  HTML page. On an `acceptingBody` route the body is collected after the filters and before the
  action, so moving a token check into the action buffers an anonymous client's body (ADR 0070
  decision 10 forbids it). Reported for #464 as gap G1 with two options (drop the shape, or
  `/design-api`).
  **Why:** the issue asked for a JSON-RPC 401 body; ADR 0070's own sketch could not produce it.
  **How to apply:** when a criterion names an error body that is not `{"error": …}` on a route
  behind filters, check this first and put the owner question in step 0.
- **A Ruby gem Prose uses can be run without Rails as an oracle.** `mcp` 1.5.1 is installed for
  `~/.local/share/mise/installs/ruby/4.0.10` (also 3.4.x). Loading Prose's `tools/base.rb` and
  tool files with a stub `Mcp::ContentLookup` module, then `StreamableHTTPTransport#handle_request`
  on a `Rack::MockRequest.env_for`, gave the exact `tools/list` JSON and every transport status
  and message. Issue summaries had missed: DELETE is 200 `{"success":true}`, wrong `Accept` is
  406 and wrong `Content-Type` 415, a missing argument is an `isError` tool result with plain
  text, `$schema` in every input schema, four-hint annotations with gem defaults.
  **How to apply:** for a port of a gem-backed endpoint, look for the gem under mise first, and
  plan the script as a committed fixture generator. See [[cumulus-port-rest-api-facts]].
- **swift-sdk** (`modelcontextprotocol/swift-sdk`): 1.0.0 published 2026-12-16; tools 6.2.3;
  adds Yams and swift-docc-plugin to an app's graph; `StatelessHTTPServerTransport` is POST-only
  (405 otherwise), default validators include a localhost-origin check; one `Server` actor reads
  requests from a stream, so **tool handlers run off the Vapor request's task and `RequestLocal`s
  are unset there** (`RequestScope.run` is public if a plan needs to re-enter one). Read, not built.
- **`Resource("x", create:, show:, destroy:)` is how one path gets POST, GET and DELETE**;
  `.acceptingBody` defers the body on POST/PATCH/PUT only. There is no `DeleteRoute`.
  `JSONResponse.status` is a public `var`, so `noContent` with `.accepted` is a bodiless 202.
- prose-swift already has `app/helpers/JSONValue.swift` (one-pass parse, depth limit, numbers as
  `Double`, whole numbers encoded without a fraction) and `Tests/AppTests/Support/RecordingLog.swift`.
- **Check releases on the planning day.** The issue said "latest is 1.0.0-rc.2"; 1.0.0 shipped
  the next day. See [[cumulus-reprobe-issue-claims]].
- A coordinator may move the base mid-plan (a sibling port merged): re-fetch both repos and
  re-read the shared files (`configure.swift` model list, `routes.swift`, `README.md`,
  `AdminPostsTests.onlyThePostsRoutesWrite`, the seed-count line) before writing Files to Touch.
