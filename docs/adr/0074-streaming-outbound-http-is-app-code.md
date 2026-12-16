# 0074 — Streaming outbound HTTP (SSE) is app code: AsyncHTTPClient in prose-swift, no framework seam

**Status:** accepted · 2026-12-15

Issue #433. The only consumer is the AI chat port, #466 (draft 39), which
streams one Anthropic Messages API answer into the editor panel. Verdict:
**app code now; a framework seam is deferred until a second streaming
caller appears.** Cumulus changes nothing. #466 owns the client, the SSE
parser and their tests, and depends on this issue only for this ADR.

## What Prose actually does

- **One streamed call.** `AiResponseJob#perform` calls ruby_llm 1.16.0's
  `ask` with a block (`app/jobs/ai_response_job.rb:29-38`; ruby_llm pinned
  at `Gemfile.lock:358`). Each non-empty chunk is appended to
  `full_content` and broadcast to `chat_<id>`. When the stream ends, the
  job stores the assistant message (`:41`) and replaces the placeholder
  (`:43-48`). `rescue RubyLLM::Error` swaps in an escaped error box
  (`:49-55`).
- **Claude only.** The chat models are Anthropic's
  (`app/models/site_setting/ai_configuration.rb:4-8`), and
  `Ai::Client.chat` builds a `RubyLLM.chat` with that model
  (`app/services/ai/client.rb:13-16`). So the wire protocol is
  `POST /v1/messages` with `stream: true`, which answers with Server-Sent
  Events.
- **No retries.** `AiResponseJob` declares only `queue_as :default`
  (`:2`). `ApplicationJob`'s `retry_on` is commented out
  (`app/jobs/application_job.rb:3`), so a failed answer is never asked
  again.
- **Every other outbound call reads a whole response.** That covers
  image prompts, image generation (`client.rb:18-21`), Stripe, oEmbed,
  outgoing webhooks and ActivityPub delivery. None of them streams.

## What exists (verified in `.build/checkouts`)

- **Vapor's `Client` cannot stream.** `ClientResponse.body` is a collected
  `ByteBuffer?` (`vapor/Sources/Vapor/Client/ClientResponse.swift:8`).
  CumulusMail's `SendGridDelivery` uses it
  (`Sources/CumulusMail/SendGridDelivery.swift:73`).
- **AsyncHTTPClient 1.36.1 is already in Cumulus's graph** through Vapor
  4.122.1 (`Package.resolved`). Vapor requires `from: "1.24.0"`
  (`vapor/Package.swift:19`). prose-swift's `Package.resolved` on
  `origin/master` pins 1.36.2 and Vapor 4.122.2.
- **The AHC API this design uses:**
  - `HTTPClient.execute(_:timeout:logger:) async throws -> HTTPClientResponse`
    (`async-http-client/Sources/AsyncHTTPClient/AsyncAwait/HTTPClient+execute.swift:70-80`).
  - `HTTPClientResponse.Body` is an `AsyncSequence` of `ByteBuffer`
    (`AsyncAwait/HTTPClientResponse.swift:127`), with
    `collect(upTo:)` (`:156`).
  - `HTTPClientRequest(url:)` has `method`, `headers` and `body`, and
    `.bytes(ByteBuffer)` builds the body
    (`AsyncAwait/HTTPClientRequest.swift:42-63, 165`).
- **What Vapor re-exports.** Vapor re-exports only `class HTTPClient` and
  `struct HTTPClientError` from AHC
  (`vapor/Sources/Vapor/Exports.swift:2-3`). Code that names
  `HTTPClientRequest` or `HTTPClientResponse` must `import AsyncHTTPClient`
  and declare that product.
- **The shared client.** `app.http.client.shared` is one `HTTPClient` per
  application, shut down with it. Its `configuration` can be set only
  before first use; afterwards Vapor logs a warning and ignores the change
  (`vapor/Sources/Vapor/HTTP/Client/Application+HTTP+Client.swift:21-48`).
  `SendGridDelivery`'s requests go through the same client
  (`:3-8` there).
- **No Swift Anthropic SDK.** Anthropic's official SDKs cover Python,
  TypeScript, Java, Go, Ruby, C# and PHP. Swift is not one of them. No
  community package was assumed or evaluated (prime directive 3). Neither
  graph contains one.

## The surface (prose-swift, #466)

### The manifest

```swift
// Package.swift (prose-swift) — dependencies
// Streaming the Anthropic Messages API (#466, ADR cumulus 0074): Vapor's
// `Client` collects the body, and Vapor re-exports only `HTTPClient`.
// Already in the graph through Vapor, which requires `from: "1.24.0"`;
// declaring it adds no package.
.package(url: "https://github.com/swift-server/async-http-client.git", from: "1.24.0"),

// targets: App and AppTests both gain
.product(name: "AsyncHTTPClient", package: "async-http-client"),
```

### The timeouts (`app/config/configure.swift`)

```swift
// Before anything touches app.http.client.shared (Vapor ignores later
// changes). `read` is the idle time between two reads on a connection;
// Anthropic's `ping` events keep a slow stream inside it.
app.http.client.configuration.timeout = .init(connect: .seconds(10), read: .seconds(60))
```

### The SSE parser (`app/services/AI/ServerSentEvents.swift`)

```swift
/// One Server-Sent Event: the `event:` name (default "message") and the
/// `data:` lines joined with "\n".
struct ServerSentEvent: Equatable, Sendable {
    var name: String
    var data: String
}

/// Turns a byte stream into events, per the WHATWG EventSource parsing
/// rules. It buffers bytes until a line ends and decodes only whole lines.
/// LF never occurs inside a multi-byte UTF-8 sequence, so a character split
/// across two buffers is decoded once, whole.
struct ServerSentEventParser {
    /// A line longer than this throws `.lineTooLong` and does not grow the buffer.
    var maxLineBytes = 1 << 20

    /// The events completed by `buffer`, in order.
    mutating func feed(_ buffer: ByteBuffer) throws(AnthropicError) -> [ServerSentEvent]
}
```

### The client (`app/services/AI/AnthropicMessages.swift`)

```swift
import AsyncHTTPClient
import Vapor

/// One streamed Messages API call. Rails analogue: ruby_llm's
/// `chat.ask(content) { |chunk| … }`.
struct AnthropicMessages: Sendable {
    let apiKey: String
    let client: HTTPClient
    /// Tests point it at a stub; production never sets it.
    var baseURL = "https://api.anthropic.com"
    /// The wait for the response head. The body is bounded by the client's idle `read` timeout instead.
    var headTimeout: TimeAmount = .seconds(60)

    /// Posts `request` with `stream: true` and calls `onText` with each
    /// `text_delta`, in order, inside the caller's task. Returns the stop
    /// reason from `message_delta` once `message_stop` arrives.
    func stream(
        _ request: MessagesRequest,
        onText: (String) async throws -> Void
    ) async throws -> StopReason
}

/// Every way a streamed answer fails, except cancellation. The API key
/// never appears in any of them.
enum AnthropicError: Error, Equatable {
    /// A non-2xx answer. `type` and `message` come from Anthropic's
    /// `{"type":"error","error":{…}}` body, or `message` is the body text, redacted.
    case rejected(status: Int, type: String?, message: String)
    /// An `event: error` in the middle of the stream (e.g. `overloaded_error`).
    case streamError(type: String, message: String)
    /// `stop_reason: "refusal"`.
    case refused
    /// No answer, or the answer stopped arriving: connect timeout, head
    /// timeout, idle read timeout, dropped connection, or a body that ended
    /// before `message_stop`.
    case transport(String)
    /// The API key holds a control character, or a line ran past `maxLineBytes`.
    case invalid(String)
}
```

### The job (`app/jobs/AiResponseJob.swift`)

The broadcast spelling is ADR 0071's (#430): `streams.broadcast(to:_:)` neither
awaits nor throws, and a chunk is `.append(_:text:)`, which escapes it.

```swift
import CumulusQueue

struct AiResponseJob: Job {
    var chatID: ObjectID
    var userMessageID: ObjectID          // the question this job answers (decision 5)
    var quickAction: QuickAction?
    var titleOverride: String?
    var subtitleOverride: String?

    /// Prose asks once (no `retry_on`); a second ask costs money and repeats text.
    static var maxAttempts: Int { 1 }

    func perform(_ job: JobContext) async throws {
        let streams = job.application.cumulus.streams
        let chat = try await Chat.find(\.id, chatID, on: job.db)
        // A rerun after a shutdown may find the answer already stored.
        if let stored = try await Message.where(\.replyToID == userMessageID).first(on: job.db) {
            streams.broadcast(to: .chat(chat.id), .replace(chat.streamingMessageID, AssistantMessage(stored)))
            return
        }
        // Read here, never stored in the payload (owner decision 5).
        guard let key = Environment.get("ANTHROPIC_API_KEY"), !key.isEmpty else { return }

        streams.broadcast(to: .chat(chat.id), .append("ai-messages", AssistantStreaming(chat: chat)))
        let anthropic = AnthropicMessages(apiKey: key, client: job.application.http.client.shared)
        let request = try await MessagesRequest.chat(chat, answering: userMessageID, quickAction: quickAction,
                                                     titleOverride: titleOverride, subtitleOverride: subtitleOverride,
                                                     settings: .current(on: job.db))
        var full = ""
        do {
            _ = try await anthropic.stream(request) { text in
                full += text
                streams.broadcast(to: .chat(chat.id), .append(chat.streamingContentID, text: text))
            }
        } catch let error as AnthropicError {
            // Prose's rescue: an escaped error box. Nothing is stored and the job is not retried.
            streams.broadcast(to: .chat(chat.id), .replace(chat.streamingMessageID, AssistantError(error)))
            return
        } catch where Task.isCancelled {
            throw CancellationError()       // shutdown: let the queue release the job (decision 5)
        }
        let answer = try await Message.create(.init(chatID: chat.id, role: .assistant, content: full, replyToID: userMessageID), on: job.db)
        streams.broadcast(to: .chat(chat.id), .replace(chat.streamingMessageID, AssistantMessage(answer)))
    }
}
```

## Decisions

### 1. Framework or app: app code, with the seam deferred (question 1)

There is one call site and one provider. Rails has no analogue: it leaves
outbound HTTP to gems. A CumulusCore seam such as
`app.cumulus.http.events(POST:…)` would make CumulusCore declare
AsyncHTTPClient directly, which the dependency rule treats as an addition.
It would also fix an API from a single caller. Prose's other outbound
calls do not stream, so none of them would use it.

The seam waits for a second streaming caller in a Cumulus app. That
caller's needs and this ADR's parser are then the requirements.
`ServerSentEventParser` has no AHC or Vapor types beyond `ByteBuffer`, so
lifting it later is a move, not a rewrite.

### 2. prose-swift declares the `AsyncHTTPClient` product (question 2)

This is a port decision, and #466's body records it. The package is
already resolved through Vapor, so the declaration adds no package and
moves no pin.

- **Floor.** `from: "1.24.0"`, Vapor's own floor, so the app never fights
  Vapor's resolution.
- **Comment.** The manifest comment states why, as the MongoKitten and
  swift-cmark entries already do.
- **Build check (#466).**
  - After adding the declaration, `swift package resolve` must leave
    `Package.resolved` unchanged: async-http-client stays 1.36.2, the
    version Vapor resolves there.
  - `swift build` must pass.
  - `.seconds(…)` must type-check with only `import AsyncHTTPClient`.
    AHC's README does the same (`README.md:31-35`). If the toolchain
    refuses it, #466 adds the `NIOCore` product of swift-nio, which is
    also already in the graph, and records that here.

The APIs this ADR names were read at 1.36.1, Cumulus's pin. #466 confirms
them at 1.36.2 (a patch release) in its build.

### 3. SSE parsing: an app-code parser over bytes, with unit tests (question 3)

The parser lives in prose-swift next to the client. It follows the WHATWG
EventSource parsing rules, restricted to the fields that matter here:

- **Lines.** A line ends at LF, CR, or CRLF. A CRLF split across two
  buffers is one line end, not two.
- **Bytes before text.** Bytes are buffered until a line ends. Only whole
  lines are decoded as UTF-8, so a multi-byte character split across
  buffers is never decoded in halves. A leading UTF-8 BOM on the first
  line is dropped.
- **Fields.**
  - Anything before the first `:` is the field name. After the colon, a
    single leading space is removed.
  - `event` sets the name, which defaults to `"message"`.
  - `data` appends its value plus `"\n"`. At dispatch the last `"\n"` is
    removed, which gives multi-line `data` its standard joining.
  - `id` and `retry` are ignored: there is no reconnection, see decision 4.
  - Unknown fields are ignored.
- **Comments.** A line starting with `:` is a comment, such as a
  `: keep-alive` line. It is skipped.
- **Dispatch.** A blank line dispatches the pending event if its data is
  non-empty. When the stream ends, an event without its blank line is
  discarded, per the spec.
- **Bound.** A line longer than `maxLineBytes` (1 MiB) throws
  `.invalid`. Anthropic's lines are one JSON object each, far smaller.

The client then maps events to outcomes. Each `data` is decoded as JSON
by its `type`:

| Event | What the client does |
|---|---|
| `content_block_delta` with `delta.type == "text_delta"` | Calls `onText(delta.text)` |
| `content_block_delta` with any other delta type (`thinking_delta`, `signature_delta`, `input_json_delta`) | Ignores it |
| `message_start`, `content_block_start`, `content_block_stop`, `ping`, unknown events | Ignore them. The API may add event types; ignoring unknown ones keeps the client working when it does |
| `message_delta` | The client keeps `delta.stop_reason`. `"refusal"` throws `.refused` |
| `message_stop` | Returns the stop reason |
| `error` | Throws `.streamError(type:message:)` |

**Parser tests** (prose-swift `AppTests`, pure, no network). Each feeds
the same fixture bytes split at **every** byte offset, and in one-byte
buffers. Every split must give the same events.

- **Split lines:** LF, CRLF, a lone CR, and a CRLF split across buffers.
- **Multi-line data:** two `data:` lines join with `"\n"`. `data:x` and
  `data: x` give the same value.
- **A split UTF-8 sequence:** "é" (2 bytes) and an emoji (4 bytes), each
  split at every interior byte.
- **A keep-alive comment** (`: keep-alive`) dispatches nothing.
- **A `ping` event** is ignored.
- **An `error` event** throws `.streamError` (see the client tests below).
- **Edge cases:** a BOM, an event cut off at end of stream, an over-long line.

### 4. Timeouts and errors: what the job sees (question 4)

| Failure | Mechanism (verified) | What `stream` throws |
|---|---|---|
| Connect timeout | AHC's `connect`, default 10 s (`HTTPClient.swift:1272, 1278-1280`); set explicitly in `configure.swift` | `.transport` (from `HTTPClientError.connectTimeout`) |
| No response head | `execute(_:timeout:)` with `headTimeout` 60 s. The deadline task is cancelled as soon as the head arrives (`HTTPClient+execute.swift:173-178`), so it does **not** bound the body | `.transport` (from `HTTPClientError.deadlineExceeded`) |
| Read timeout between events | The client's `timeout.read`, 60 s. It becomes the per-request `idleReadTimeout` (`ConnectionPool/RequestOptions.swift:44`), enforced by the HTTP/1 and HTTP/2 handlers. The timer restarts on every read. Anthropic's `ping`s keep a slow answer alive | `.transport` (from `HTTPClientError.readTimeout`, `HTTPClient.swift:1646`) |
| Non-2xx answer with a JSON body | The client reads `body.collect(upTo: 64 KiB)` and decodes `{"type":"error","error":{"type","message"}}`. Body text that is not that shape is kept, redacted | `.rejected(status:type:message:)` |
| `event: error` mid-stream | Parser and client, decision 3 | `.streamError(type:message:)` |
| `stop_reason: "refusal"` | Client | `.refused` |
| Dropped connection, or end of body before `message_stop` | AHC throws, or the body sequence ends early | `.transport` |

There is no total deadline. `max_tokens` bounds the answer, and the
idle-read timeout bounds every gap. There is no reconnect or resume: the
Messages API has none, and the job's error box is Prose's behaviour.
`AiResponseJob` catches every `AnthropicError` and shows the escaped
error box, so the partial answer is not stored. #466's criteria already
require this.

The idle-read timeout is client-wide, so it also applies to SendGrid's
requests. Their own 30-second deadline is shorter, so they are unaffected.

**Unverified, a named check for #466:** whether Anthropic's `ping`s arrive
more often than every 60 s while the model thinks with `display`
omitted. The manual check with a real key must include a long answer at
the configured model. If it times out, raise `read` and record the
measured gap here.

### 5. Cancellation, and a job that does not answer twice (question 5)

**The stream stops.** `onText` runs inside the job's task, so there is no
unstructured `Task` and no `AsyncThrowingStream` producer to leak. At
shutdown the worker cancels `perform` after its 8-second grace (ADR 0040
decision 7). What happens next depends on where the job is waiting:

- **Before the head arrives**, `execute`'s cancellation handler cancels
  the transaction (`HTTPClient+execute.swift:195-197`).
- **While awaiting the next body buffer**, the body iterator's
  cancellation handler
  (`swift-nio/Sources/NIOCore/AsyncSequences/NIOThrowingAsyncSequenceProducer.swift:568, 695`)
  calls the delegate's `didTerminate`. The delegate is AHC's
  `Transaction` (`AsyncAwait/Transaction.swift:413`), which fails the
  request and closes it (`:335-360`).

AHC may surface cancellation as `HTTPClientError.cancelled` rather than
`CancellationError`. So the job rethrows `CancellationError` whenever
`Task.isCancelled`, as shown in the job code above, and never turns a
cancellation into an error box. The queue then releases the job without
counting the attempt.

**What #466 must do about non-idempotence:**

- **`maxAttempts` is 1.** Prose never retries (`retry_on` is commented out).
  A retry would pay twice and re-stream text. Provider failures do not
  throw anyway, because the job handles them. A Mongo failure parks the
  job as failed, and the placeholder stays, as Prose's would after an
  unhandled exception.
- **The payload carries `userMessageID`.** The stored assistant message
  gets `replyToID`, with a **unique index**.
  - A rerun first looks for the reply. If it finds one, it broadcasts the
    replace and returns without asking again. This covers a shutdown
    landing between the save and the job's completion record.
  - A duplicate insert fails on the index instead of storing a second answer.
- **A rerun after a shutdown asks again.** Nothing was stored, because
  the save comes after the stream. Its fresh placeholder replaces the old
  one in an open page: Turbo's `append` first removes target children
  whose `id` matches one in the template (`removeDuplicateTargetChildren`
  in the vendored `turbo.min.js`). The page therefore never shows two
  half-answers.

### 6. Secrets (question 6)

The key travels only in the `x-api-key` header, with
`anthropic-version: 2026-10-21` and `content-type: application/json`. No
sampling parameters are sent: version 2026-10-21 rejects them, and #466
sends none.

The job reads `ANTHROPIC_API_KEY` when it runs, never at enqueue, and the
payload holds only the ids and strings listed above. `AnthropicMessages`
follows `SendGridDelivery`'s rules
(`SendGridDelivery.swift:39-42, 62-69, 93-110`):

- A key with a control character is refused before any request, as
  `.invalid`.
- Every error string replaces the key with `[redacted]`.
- `description`, `debugDescription` and `customMirror` never show the key.
- `execute` is called with no `logger`, which means AHC's disabled logger
  (`HTTPClient+execute.swift:48`).

**A named check for #466:** a trace-level capturing logger on the stub
test sees no key. The client's background-activity logger is the app
logger, and this ADR did not audit every line it writes.

### 7. Testing: a stub server in the test process, plus pure parser tests (question 7)

CumulusMail tests SendGrid against a second Vapor `Application` bound to
`127.0.0.1` on an ephemeral port, recording each request. The delivery's
`package` `baseURL` points at it
(`Tests/CumulusMailTests/SendGridTestSupport.swift:68-80, 108-132`;
`SendGridDelivery.swift:47-52`). #466 does the same in prose-swift's
`AppTests`, with its own small stub; nothing is shared from cumulus's
test target.

- **Streaming stub.** The route answers
  `Response(body: .init(asyncStream: { writer in … }))`
  (`vapor/Sources/Vapor/Response/Response+Body.swift:200`). It writes the
  fixture's buffers with short sleeps between them, so they are likely to
  arrive as separate reads.
- **Short timeouts.** The client under test is its own `HTTPClient` with
  short timeouts (`read: .milliseconds(200)`). `AnthropicMessages` takes
  any `HTTPClient` and a `baseURL`, so the test controls both. The test
  shuts that client down.
- **Splits are not proven here.** TCP may coalesce writes, so the stub
  tests do not prove awkward splits; decision 3's pure parser tests do.

The client tests against the stub:

1. **Request.** Method, path `/v1/messages`, headers (`x-api-key`,
   `anthropic-version`, `content-type`), and a body with `stream: true`,
   `model`, `max_tokens`, `system` and `messages`, compared by key.
2. **A recorded answer** (`message_start` … `message_stop`, with a
   `ping` and a `thinking_delta`). `onText` gets exactly the text deltas,
   in order.
3. **`event: error` mid-stream** throws `.streamError`, after the text
   before it was delivered.
4. **A non-200 answer** (429, and 400 with Anthropic's JSON body) throws
   `.rejected` with the parsed type and message.
5. **`stop_reason: "refusal"`** throws `.refused`.
6. **Stalls and drops.**
   - A stub that writes `message_start` and then stalls throws a
     `.transport` read timeout.
   - A stub that closes before `message_stop` throws `.transport`.
7. **Cancellation mid-stream.** The test cancels the task after the first
   delta. `stream` throws `CancellationError`, or the job rethrows it, and
   the stub's next write fails, showing the connection closed. That the
   stub's write fails is itself a named check: if Vapor's writer does not
   report it, the test instead asserts the stub's handler returns within
   a second.
8. **Redaction.** A rejected answer whose body echoes the key comes back
   `[redacted]`. A capturing logger at `.trace` never sees the key.

No test calls Anthropic. The manual check with a real key stays in
#466's PR.

## Rejected

- **A CumulusCore seam (`app.cumulus.http.events(…)`).** One caller, one
  provider, and a new direct dependency for CumulusCore. It is more magic
  than it's worth until a second caller exists.
- **Only the SSE parser in CumulusCore.** No second parser consumer
  exists. The broadcast work (ADR 0071) *writes* SSE to browsers; it does
  not parse it. A framework type with one app caller is speculative
  (prime directive 2).
- **Vapor's `Client`.** Its response body is collected
  (`ClientResponse.swift:8`), so the first text would arrive only when the
  whole answer had.
- **An `AsyncThrowingStream<String, Error>` return value.** It needs an
  unstructured producer task and relies on `onTermination` to cancel it.
  A closure called in the job's own task gives cancellation for free and
  reads like ruby_llm's block.
- **A dedicated `HTTPClient` for Anthropic.** It would scope the read
  timeout to one host, but the app would then own a client to shut down.
  The shared client's 60-second idle read harms no other caller.
- **A Swift Anthropic SDK from the community.** None was evaluated, it
  would be a new package, and the endpoint is one POST.

## Rails analogue and the divergence

ruby_llm's `chat.ask(content) { |chunk| … }`, over Faraday's streaming
adapter, is a gem, not Rails. Cumulus also leaves outbound HTTP to the
app, so the analogue holds. The divergences:

- **Direct HTTP.** There is no LLM abstraction. The request is Anthropic's
  wire format, typed as `MessagesRequest`.
- **Typed failures.** Errors are one `AnthropicError` enum, not one rescue
  class with a message string.
- **No double answers.** `maxAttempts = 1`, as in Prose, but a
  shutdown-cancelled job runs again, and a unique `replyToID` keeps a
  rerun from storing a second answer. Prose loses the answer when a
  worker dies, and could store it twice.

## What the implementation touches

- **Cumulus:** nothing. No target, type, dependency or test changes.
- **prose-swift (#466):**
  - `Package.swift`: the `AsyncHTTPClient` product on `App` and
    `AppTests` (decision 2).
  - `app/config/configure.swift`: the client timeouts (decision 4).
  - `app/services/AI/ServerSentEvents.swift`: the parser.
  - `app/services/AI/AnthropicMessages.swift`: the client,
    `MessagesRequest`, `StopReason` and `AnthropicError`.
  - `AiResponseJob`: decision 5's `userMessageID`, the `replyToID` unique
    index on `Message`, and `maxAttempts = 1`.
  - Tests: decision 3's parser tests and decision 7's stub tests.

## Out of scope

- Inbound streaming to browsers: ADR 0071 (#430) decides whether
  broadcasts use SSE.
- MCP's streamable HTTP transport. Prose answers it whole (#464, draft 37).
- Non-streaming AI calls and image generation (#466, #467).
- Escaping chunks as text: owner decision 2, handled in #466 and ADR 0071.
- Model ids, `max_tokens`, prompts and conversation types, all #466's.
- Tool use and `input_json_delta` assembly: Prose sends no tools.
