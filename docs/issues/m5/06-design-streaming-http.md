---
title: "Design: streaming outbound HTTP (SSE)"
labels: [complexity:high, area:core, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M5, pulled only by AI chat (draft 39). The first question is whether this
is framework work at all.

Prose streams one outbound response, in one place:
`AiResponseJob` calls ruby_llm 1.16.0's `ask` with a block and broadcasts
each chunk as it arrives (`ai_response_job.rb:28-38`), then saves the whole
message and replaces the placeholder (`:41-48`). The chat models are all
Claude (`site_setting/ai_configuration.rb:4-8`), so the stream is
Anthropic's Messages API with `stream: true`, which answers Server-Sent
Events. Every other outbound call in Prose reads a whole response:
the image prompt suggester (`ai/image_prompt_suggester.rb:11`), image
generation through Gemini or OpenAI (`ai/client.rb:18-21`), Stripe, oEmbed,
outgoing webhooks and ActivityPub delivery.

What exists:
- CumulusMail's `SendGridDelivery` uses Vapor's `Client`
  (`SendGridDelivery.swift:73`), whose `ClientResponse.body` is a
  collected `ByteBuffer?`: no streaming.
- AsyncHTTPClient 1.36.1 is already in the resolved graph through Vapor
  4.122.1, and its `HTTPClient.execute(_:timeout:)` returns a response
  whose body is an `AsyncSequence` of buffers. Vapor re-exports only
  `class HTTPClient` and `HTTPClientError` (Vapor's `Exports.swift`), not
  `HTTPClientRequest` or `HTTPClientResponse`, so code that names them
  must `import AsyncHTTPClient` and declare that product.
- No Swift package for the Anthropic API was assumed or checked (prime
  directive 3).

## App-developer API
Two candidate shapes. `/design-api` picks one, or neither.

**A. App code, no framework change** (prose-swift declares the
`AsyncHTTPClient` product of a package already in its graph):
```swift
// app/services/AnthropicClient.swift
import AsyncHTTPClient

func streamMessage(_ body: MessagesRequest, apiKey: String,
                   client: HTTPClient) -> AsyncThrowingStream<String, any Error> {
    // POST /v1/messages, stream: true; read response.body line by line,
    // yield each content_block_delta's text (≈40 lines of SSE parsing)
}

// AiResponseJob.perform
for try await delta in anthropic.streamMessage(request, apiKey: key, client: job.application.http.client.shared) {
    full += delta
    try await job.application.cumulus.streams.broadcast(to: Streams.chat(chat.id), .append(…, TextChunk(delta)))
}
```

**B. A framework seam** in CumulusCore:
```swift
for try await event in try await app.cumulus.http.events(POST: url, headers: h, json: body) {
    // event.name == "content_block_delta", event.data: String
}
```

The ADR must decide:
1. **Framework or app.** One call site, one provider. "More magic than
   it's worth" is a valid verdict. Option A adds no package to Cumulus;
   option B makes CumulusCore declare `AsyncHTTPClient` directly, which
   the dependency rule treats as an addition needing this ADR.
2. **If app code:** whether declaring the `AsyncHTTPClient` product in
   prose-swift is a port decision recorded in draft 39, and confirm by a
   build that the package version is the one Vapor resolves.
3. **SSE parsing.** Lines, `event:`/`data:` fields, multi-line `data`,
   comments and keep-alives, a partial UTF-8 sequence split across
   buffers. Where the parser lives and its unit tests.
4. **Timeouts and errors.** A connect timeout, a read timeout between
   events, an `error` event mid-stream, a non-200 answer whose body is
   JSON. What the job sees for each.
5. **Cancellation.** The worker cancels a running job after 8 seconds on
   shutdown (ADR 0040 decision 7). The stream must stop and the
   connection close. `AiResponseJob` is not idempotent: a retry asks
   again and could save a second assistant message. Decide what draft 39
   must do about it.
6. **Secrets.** The API key in a header, never logged. The key is
   `ANTHROPIC_API_KEY` from the environment (owner decision 5,
   2026-12-15), not an encrypted setting. The job reads it when it runs;
   it is never in the job's stored payload.
7. **Testing.** A local server in the test process that streams fixed
   SSE bytes, split at awkward boundaries; never the real API.

## Rails analogue / deliberate divergence
ruby_llm's `chat.ask(content) { |chunk| … }` over Faraday's streaming
adapter. There is no Rails framework analogue: Rails leaves outbound HTTP
to gems. That is the argument for option A.

## Acceptance Criteria
- [ ] An ADR is accepted that answers questions 1–7 and states its
      verdict: framework seam, app code, or app code now with the seam
      deferred until a second caller appears.
- [ ] The ADR shows `AiResponseJob`'s streaming loop as prose-swift would
      write it under the chosen option.
- [ ] If the verdict is app code, draft 39 gains the parser and its tests,
      and the ledger drops `06` from draft 39's dependencies or keeps it
      only for the ADR.
- [ ] The ADR names the tests for the parser: split lines, multi-line
      data, a split UTF-8 sequence, a keep-alive comment, an `error`
      event, a non-200 answer, cancellation mid-stream.

## Tests
None. This is a design issue; draft 39 (or a framework issue the ADR
files) carries the tests.

## Out of scope
- Inbound streaming responses to browsers (draft 03 decides whether
  broadcasts use SSE).
- MCP's streamable HTTP transport (draft 37): Prose answers it whole.
- Non-streaming AI calls and image generation (drafts 39, 40).
- Prose's raw-HTML chunk append, a Prose defect the owner decided to fix
  (owner decision 2, 2026-12-15), handled in drafts 03 and 39.
