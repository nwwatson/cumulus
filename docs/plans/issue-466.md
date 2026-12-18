# Issue #466: Port: AI chat per post — Anthropic Messages API streamed over the `chat_<id>` broadcast

## BLOCKED: framework gap G1 (`TurboStream.remove`)

**Read this first.** Prose's answer to a sent message removes the empty
state and appends the user's message
(`app/views/admin/ai/messages/create.turbo_stream.erb:2`,
`turbo_stream.remove "ai-empty-state"`). Cumulus's `TurboStream` has only
`append`, `append(_:text:)` and `replace`
(`Sources/CumulusView/TurboStream.swift`). There is no `remove`.

- **This is a known, pre-authorised addition, not a design question.** ADR
  0063 decision 1: "`remove`, `prepend`, `update`, `before` and `after` are
  added when a port pulls one; each is one more case with the same
  rendering." Its survey notes "Both `remove`s are in admin AI code (M5)".
  No new ADR is needed. ADR number 0091 stays unused.
- **What the gap issue must deliver (cumulus, its own PR):**
  `public static func remove(_ target: String) -> TurboStream`, rendering
  `<turbo-stream action="remove" target="…"></turbo-stream>` (Turbo's
  `remove` takes no `<template>`), and `RenderedTurboStreams`
  (CumulusTesting) reading it back as `(action: "remove", target:, html: "")`.
  Tests in CumulusViewTests and CumulusTestingTests. The type's doc comment
  ("Only `append` and `replace`") changes with it.
- **The pipeline stops here until that lands** and the shared cumulus
  checkout holds it. This plan is written against `.remove("ai-empty-state")`
  existing. Step 0 checks for it and stops if it is absent. The implementer
  must not substitute a workaround.
- **The owner's alternative, if they would rather not add the action:** put
  the empty state inside `#ai-messages` and answer the chat's first message
  with `.replace("ai-empty-state", AdminAiMessage(…))`, later ones with
  `.append`. It needs no framework change but a second tab keeps its empty
  state, which Prose's unconditional `remove` clears. That is the owner's
  decision, not the implementer's.

No other gap was found. Outbound streaming (ADR 0074), broadcasts and
`.append(_:text:)` (ADR 0071), `streams.record` and `NestedResource` with a
two-segment name all exist in the shared checkout.

## Where the work happens

- **Code:** a new prose-swift worktree
  `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-466`, cut from
  prose-swift `origin/master` (`ace1337` when this was written). Every path
  below starting `app/`, `Tests/`, `bin/` or a root file is in that worktree.
- **Framework:** prose-swift builds against the shared checkout
  `/Users/nwwatson/Projects/full-stack-vapor/cumulus`. Read it; never edit,
  move, pull or rebuild it. When this was written it was on branch
  `m6-guides-milestone` and did **not** contain cumulus `origin/master`'s tip
  (`1e478ea`). It does hold `Sources/CumulusCore/Streams/` and
  `TurboStream.append(_:text:)`. The coordinator moves it.
- **Cumulus PR:** only this plan, the ticked box for #466 in
  `docs/issues/m5/README.md` (line 510, `- [ ] #466 (39-port-ai-chat)`,
  ticked as `- [x] … — nwwatson/prose-swift#<PR>`), and `Closes #466`.
- **Rails source:** `/Users/nwwatson/Projects/full-stack-vapor/prose-rails`
  (`c176ff7`), read-only.
- **Heavy runs** go through
  `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 466 <cmd>`.
  Use the session's private Mongo through `CUMULUS_TEST_MONGO_URL`.

## Understanding

Port Prose's per-post AI chat to prose-swift: an AI tab in the post editor's
drawer, two write routes, two models, one job that streams an Anthropic
Messages API answer into the page over the `chat_<id>` broadcast, and the
client and SSE parser that ADR 0074 assigns to app code. The issue's final
section ("Changes from the accepted M5 ADRs") overrides the earlier ones.

**What already exists in prose-swift (`ace1337`), verified:**

- `Package.swift` already declares `async-http-client` `from: "1.24.0"` and
  the `AsyncHTTPClient` product on `App` and `AppTests` (#469 added it, with
  a comment naming #466). **No manifest change.** `Package.resolved` must
  still be unchanged after `swift package resolve`.
- `SiteSetting.aiModel` and `aiMaxTokens` exist with the settings form
  (#447). `SiteSetting.aiModels` is Prose's three 2025 ids, hard-coded
  (`app/models/SiteSetting+AI.swift`), and the model default is
  `claude-sonnet-4-5-20250929`. **This plan replaces the list.**
- `IntegrationKeys.anthropic` (presence of `ANTHROPIC_API_KEY`, read at
  boot) and the settings page's "Configured"/"Not configured" line exist.
  The "says Not configured" criterion is pre-satisfied
  (`AdminSettingsTests`); this plan adds no settings-page markup.
- `Post.editable(by:)` (#483), `lib/markdown.js` and `lib/request.js`
  (byte-identical to Prose's, with `requestTurboStream`) and
  `editor_drawer_controller.js` (byte-identical, already knows an `ai` tab).
- **Not there:** `app/services/AI/`, `Chat`, `Message`, any AI view,
  `ai_chat_controller.js`, `streaming_markdown_controller.js`,
  `markdown_render_controller.js`, the HTTP client timeouts, and
  `ANTHROPIC_API_KEY` in `compose.yaml` and `.env.example` (the README says
  #466 adds them).
- **Streams route:** `app/config/admin_streams_routes.swift`,
  `app/streams/StreamName+Prose.swift` and the `adminStreams` group in
  `routes.swift` are **not** on `origin/master`. They are in the open
  prose-swift PR #60 (#458, branch `issue-458-membership-tiers`). See step 1.

**Facts checked outside the repo (2026-12-17, public docs, no key):**

- `platform.claude.com/docs/en/about-claude/models/overview.md` lists the
  current ids `claude-opus-5-5`, `claude-sonnet-5-5`, `claude-haiku-5-5` and
  `claude-fable-5-2`. All are dateless pinned ids.
- `platform.claude.com/docs/en/api/versioning.md` and the 2026-10-21
  migration guide: the header is `anthropic-version: 2026-10-21`; a request
  with `temperature`, `top_p` or `top_k` is a 400; `x-api-key` is still
  accepted for raw HTTP.
- The streaming guide: event names and shapes are as ADR 0074 decision 3
  lists them; `ping` events may arrive at any point; a mid-stream error is
  `event: error` with `{"type":"error","error":{"type","message"}}`.
- Opus 5.5 thinks adaptively, always on. Thinking tokens count against
  `max_tokens`. See interpretation 6 and Risks.

### Interpretations this plan is written against (flag to the owner)

1. **"A list the app reads from configuration" is a Swift constant in
   `app/config/`,** as `importmap.swift` is, not an environment variable.
   The settings validation is a static rule with no application to read, and
   no Prose need pulls a per-deploy list. The list is
   `["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5", "claude-fable-5-2"]`;
   the default is the first.
2. **Retired ids stay valid to keep, and fall back at use.** Every
   `SiteSetting` prose-swift has created so far stores
   `claude-sonnet-4-5-20250929`. The model rule runs on every save of the
   settings document (the newsletter settings page and the ActivityPub key
   pair save it too), so simply dropping the 2025 ids would make those
   unrelated saves fail. The plan keeps Prose's three ids as
   `retiredAIModels`: the rule accepts them, the form does not offer them,
   and `SiteSetting.chatModel` answers the default for them.
3. **The standalone conversation page (`GET …/ai/conversation`) is not
   ported.** Prose reaches it only through "Clear conversation"'s
   `Turbo.visit` and the no-JavaScript twin of sending a message; no view
   links it, and it has no input box. Both redirects go to the post's edit
   page instead. "Every AI route" therefore means the two `POST` routes.
4. **"Clear conversation" answers with a Turbo Stream** that replaces the
   panel's conversation (a new `<turbo-stream-source>` for the new chat, an
   empty `#ai-messages` and the empty state), with a 303 to the edit page
   for any other request. The editor stays on screen. Prose leaves the
   editor (and its fix was only "the newest chat wins").
5. **History.** The request's `messages` are the chat's stored messages
   created up to the user message the job answers, oldest first, ending
   with that message. Later messages are left out. Prose replays everything
   except the newest user message and then repeats the job's own content,
   which duplicates a question when two are sent quickly.
6. **An answer with no text is an error box, and nothing is stored.** A
   stream can end normally with no `text_delta` (for example
   `stop_reason: "max_tokens"` reached while thinking). Prose would store an
   empty message, which the API then rejects on the next turn.
7. **The key is read when the job runs, through a seam.** ADR 0074's sample
   calls `Environment.get` inside `perform`. Tests cannot set a process
   variable safely (suites run in parallel), so the job reads
   `job.application.anthropic.apiKey()`, a closure whose default reads
   `ANTHROPIC_API_KEY` from the environment at call time. Nothing stores the
   key. "AI configured" stays `app.integrationKeys.anthropic`.
8. **"New AI conversation" sits in the AI tab's quick-action row,** not the
   drawer header. The header belongs to `AdminEditorDrawer`, shared with
   pages and newsletters, and a component cannot take a named slot (ADR
   0009: only a layout is filled). Moving it into the header is six call
   sites and is left to the owner.
9. **The configured check runs before the post lookup** (a before filter).
   Prose looks the post up first, so with AI off an unknown slug is a 404
   there and a redirect here. Nothing leaks either way.
10. **A stored message's fallback markup is escaped text.** Prose prints
    `simple_format(message.content)`, which lets sanitised HTML through,
    before `markdown-render` replaces it. The port prints the text escaped.
11. **Blank content is a bare 422** (`throw Abort(.unprocessableEntity)`, as
    `NavigationOrderController` does), checked before any chat is created.
    Prose creates the chat first.
12. **`content_override` is not ported.** Prose's job accepts it but its
    script never sends `post_content`.

## Milestone

M5, track E (owner decision 1, 2026-12-15: AI is kept). The Prose need is
the editor's AI assistant: `Admin::Ai::MessagesController`,
`Admin::Ai::ConversationsController`, `AiResponseJob`, `Ai::SystemPrompts`,
`Ai::PostContextBuilder` and the `chat_<id>` broadcast. #467 (AI featured
images) builds on it.

## ADR Coverage

No new app-developer-facing API in Cumulus. Everything here is app code.

- **ADR 0074** (accepted): the client, the SSE parser, timeouts, error
  mapping, cancellation, `userMessageID`, the unique `replyToID` index,
  `maxAttempts = 1`, secrets rules and the test list. This plan follows it,
  with interpretation 7 as the one stated deviation from its sample code.
- **ADR 0071** (accepted): `StreamName`, `Broadcasts`,
  `subscription(to:on:)`, `<TurboStreamSource>`, `streams.broadcast(to:_:)`
  (not `async`, not `throws`), `.append(_:text:)`, `streams.record`.
- **ADR 0063** (accepted): `FormOutcome.stream`, and decision 1 covers gap
  G1's `remove`.
- **ADR 0064**: `NestedResource`. **ADR 0040**: the job. **ADR 0034**: the
  sparse unique index.
- **0091 is not used.**

## Files to Touch

All in prose-swift unless marked. **[shared]** marks a file a parallel
session (#463 REST API, #458 tiers) also edits: keep the edit to the lines
named, rebase late and keep both sides' lines.

**New: configuration and models**

- `app/config/AIModels.swift` — `SiteSetting.aiModels` (the four current
  ids), `defaultAIModel`, `retiredAIModels`; moved out of
  `SiteSetting+AI.swift` so the list reads as configuration.
- `app/config/AnthropicSettings.swift` — `AnthropicSettings` (`baseURL`,
  `apiKey: @Sendable () -> String?`) and `Application.anthropic`, with a
  default when nothing set it. Interpretation 7.
- `app/models/Chat.swift` — `@Model("chats")`: `postID`, `userID`,
  `conversationType` (enum with one case, `chat`), timestamps; index
  `(postID, userID, conversationType, createdAt)`; `Chat.current(for:user:on:)`
  (newest, or a new one), `Chat.start(for:user:on:)`, `streamingMessageID`,
  `streamingContentID`, `messages(on:)`.
- `app/models/Message.swift` — `@Model("messages")`: `chatID`, `role`
  (`user`, `assistant`), `content`, `replyToID: ObjectID?`, timestamps;
  indexes `(chatID, createdAt)` and `replyToID` unique sparse; `domID`.
- `app/models/QuickAction.swift` — `enum QuickAction: String, Codable`
  (`proofread`, `critique`, `brainstorm`, `social`) and
  `init?(param: String?)`, where anything else is `nil`.

**New: services (`app/services/AI/`)**

- `ServerSentEvents.swift` — `ServerSentEvent`, `ServerSentEventParser`
  (ADR 0074 decision 3; about 60 lines, over bytes).
- `AnthropicMessages.swift` — the client, `MessagesRequest`, `StopReason`,
  `AnthropicError` with a `userMessage` for the error box.
- `SystemPrompts.swift` — the five prompts the UI reaches, verbatim.
- `PostContext.swift` — `PostContextBuilder`'s text, the block-aware plain
  text and the 50,000-character truncation.
- `MessagesRequest+Chat.swift` — builds the request from a chat, the user
  message, the quick action, the overrides and the settings.

**New: job, controllers, routes, filter**

- `app/jobs/AiResponseJob.swift` — ADR 0074's job.
- `app/controllers/admin/AiMessagesController.swift` — `create`.
- `app/controllers/admin/AiConversationsController.swift` — `create`.
- `app/config/admin_ai_routes.swift` — `adminPostAiMessages` and
  `adminPostAiConversation`, both `NestedResource` under `adminPosts`.
- `app/filters/RequireAIConfigured.swift` — redirect to settings with the
  alert.
- `app/config/admin_streams_routes.swift`, `app/streams/StreamName+Prose.swift`
  — **only if prose-swift PR #60 has not merged**; see step 1.

**New: views and scripts**

- `app/views/components/admin/ai_panel.html` — the AI tab's content.
- `app/views/components/admin/ai_conversation.html` — `#ai-conversation`:
  the stream source, `#ai-messages`, the empty state.
- `app/views/components/admin/ai_message.html` — one stored message.
- `app/views/components/admin/ai_assistant_streaming.html` — the
  placeholder.
- `app/views/components/admin/ai_error.html` — the error box.
- `app/javascript/controllers/ai_chat_controller.js`,
  `streaming_markdown_controller.js`, `markdown_render_controller.js`.

**Edited**

- `app/models/SiteSetting+AI.swift` — the chat list leaves; `chatModel` and
  `maxTokens` (stored, else 4096) arrive.
- `app/models/SiteSetting.swift` — the `aiModel` default becomes
  `defaultAIModel`.
- `app/models/SiteSetting+Validations.swift` — the model rule accepts
  `aiModels + retiredAIModels`.
- `app/models/Post+Destroy.swift` — delete the post's chats and their
  messages (Prose `has_many :chats, dependent: :destroy`); fix the doc
  comment that says chats are not ported.
- `app/controllers/admin/AdminPostsController.swift` — `renderEdit` builds
  the AI panel's data when AI is configured.
- `app/views/admin/posts/edit.html` — the `ai` prop, the AI tab button and
  `<AdminAiPanel>`.
- `app/views/layouts/admin_editor.html` — a new `activeTab: String` prop in
  place of the literal `"settings"` (Prose: `ai` when available).
- `app/views/admin/posts/new.html`, `pages/new.html`, `pages/edit.html`,
  `newsletters/new.html`, `newsletters/edit.html` — pass
  `activeTab: "settings"`.
- **[shared]** `app/config/configure.swift` — three edits: `Chat.self,
  Message.self` in `models`; `AiResponseJob.self` in `queue.jobs`; the HTTP
  client timeouts as the first statement of `configureServices`.
- **[shared]** `app/config/routes.swift` — one group for the two AI routes;
  the `adminStreams` group and its comment if #60 has not merged.
- **[shared]** `compose.yaml`, `.env.example` — `ANTHROPIC_API_KEY`,
  optional (`${ANTHROPIC_API_KEY:-}`), with a comment.
- **[shared]** `README.md` — an "AI assistant" subsection under "Admin";
  in "Settings", replace "Nothing uses the three AI variables yet;
  cumulus#466 adds them…" with what is now true.

**Tests: new**

- `Tests/AppTests/ServerSentEventParserTests.swift`
- `Tests/AppTests/AnthropicMessagesTests.swift`
- `Tests/AppTests/AiSystemPromptsTests.swift`
- `Tests/AppTests/AiPostContextTests.swift`
- `Tests/AppTests/AiModelListTests.swift`
- `Tests/AppTests/AiChatTests.swift`, `AiChatRequestTests.swift`,
  `AiResponseJobTests.swift` — one serialized suite, `AiChatTests`, in three
  files (`extension AiChatTests`, as `AdminPostsOwnershipTests.swift` does).
- `Tests/AppTests/Support/AnthropicStub.swift` — the stub server.
- `Tests/AppTests/Support/AiChatTestDatabase.swift` — the suite's database.
- `Tests/AppTests/Fixtures/anthropic/*.sse` and `README.md`.

**Tests: edited**

- **[shared]** `Tests/AppTests/AdminPostsTests.swift` —
  `onlyThePostsRoutesWrite` gains `"POST /admin/posts/:slug/ai/messages"`
  and `"POST /admin/posts/:slug/ai/conversation"`, at the position the
  route table prints them.
- **[shared]** `Tests/AppTests/PublishScheduledPostsJobTests.swift` (~line
  68) — `AiResponseJob.name` in the exact job list, and `cumulus#466` in the
  comment.
- **[shared]** `Tests/AppTests/AppTests.swift` (~line 117) — three
  importmap keys: `controllers/ai_chat_controller`,
  `controllers/streaming_markdown_controller`,
  `controllers/markdown_render_controller`.
- `Tests/AppTests/SiteSettingValidationTests.swift`,
  `Tests/AppTests/AdminSettingsTests.swift` — the model ids they pin.
- `Tests/AppTests/AdminPostsViewTests.swift`,
  `Tests/AppTests/AdminPostsFormTests.swift` — `AdminPostsEdit(…, ai: nil)`.
- `Tests/AppTests/AdminEditorLayoutTests.swift` — `activeTab:` at each
  `Layouts.AdminEditor(` call.
- `Tests/AppTests/ProductionSettingsTests.swift` — one test: compose passes
  `ANTHROPIC_API_KEY` as `${ANTHROPIC_API_KEY:-}` and does not require it.
- The helper that keeps a developer's own key out of other suites; see
  step 11.

**Cumulus worktree**

- `docs/plans/issue-466.md` — this file.
- `docs/issues/m5/README.md` — the ticked box.

## Order of Operations

**0. Prerequisites. Stop if any fails.**

- `grep -n "func remove" /Users/nwwatson/Projects/full-stack-vapor/cumulus/Sources/CumulusView/TurboStream.swift`
  finds gap G1's factory. If not, stop and report: the gap has not landed.
- The shared checkout has `Sources/CumulusCore/Streams/Broadcasts.swift`
  and `Sources/CumulusTesting/StreamRecording.swift`.
- `git -C ../prose-swift fetch`, then cut `../prose-swift-466` from
  `origin/master`. Copy or build `app/assets/builds/tailwind.css` as the
  other port worktrees do (it is git-ignored and `PagesControllerTests`
  needs it).
- Baseline: `swift package resolve`, then `git diff --exit-code
  Package.resolved` (must be clean; async-http-client stays at Vapor's
  pin). Run `bin/check` once through the gate wrapper and note the test
  count and that no Mongo suite skipped.

**1. Streams route (depends on prose-swift PR #60).**

- If `app/config/admin_streams_routes.swift` is on `origin/master`: add
  only `static func chat(_ id: ObjectID) -> StreamName { StreamName("chat_\(id.hexString)") }`
  to `app/streams/StreamName+Prose.swift` (with `import CumulusData`).
- If not: create both files and the `routes.swift` group **byte-identical
  to PR #60's** (`git show origin/issue-458-membership-tiers:<path>`), then
  add `chat`. Identical lines merge cleanly whichever PR lands second. Do
  not copy #60's `membershipTiers` name unless the file is taken whole; if
  it is, keep it (an unused static is harmless and avoids a conflict).
- Verify: `swift build`; `App routes` lists `GET /admin/streams`.

**2. Model list and settings.**

- `AIModels.swift`, `SiteSetting.chatModel` (stored id if it is in
  `aiModels`, else `defaultAIModel`; blank falls back too, as Prose's
  `ai_model.presence || AI_MODELS.first`), `SiteSetting.maxTokens`
  (`aiMaxTokens ?? 4096`), the default, the validation.
- Update the pins in `SiteSettingValidationTests` and `AdminSettingsTests`
  (they use the 2025 ids as "a valid id"). Add `AiModelListTests`.
- Verify: those three suites.

**3. `Chat`, `Message`, `QuickAction`; register the models.**

- Collections `chats` and `messages`. `Message.replyToID` is `nil` on user
  messages and left out of the document, so the unique index is sparse
  (`Index(\.replyToID, unique: true, sparse: true)`).
- `Chat.current(for:user:on:)`: newest by `createdAt` descending for
  (post, user, `.chat`), or `start`. `Chat.start` always inserts.
- `Post+Destroy.swift`: after the post is deleted, for each chat of the
  post delete its messages, then the chat.
- Verify: `AiChatTests` model cases (step 11 list), with `App db prepare`
  run in-process by the test database helper.

**4. The SSE parser, with its pure tests.** ADR 0074 decision 3 is the
specification; copy its rule list into the doc comment. `feed` is
`throws(AnthropicError)` and an over-long line throws `.invalid`. Verify:
`ServerSentEventParserTests`.

**5. The client, with the stub and its tests.**

- `MessagesRequest` is `Encodable`: `model`, `max_tokens`, `system`,
  `messages` (`role`, `content` as a string), `stream: true`. No other key.
  No `temperature`, `top_p`, `top_k`, `thinking` or `effort`.
- Headers: `x-api-key`, `anthropic-version: 2026-10-21`,
  `content-type: application/json`. `execute` is called with no `logger`.
- A key holding a control character throws `.invalid` before any request.
- A non-2xx answer: `body.collect(upTo: 64 * 1024)`, decode Anthropic's
  error shape, else keep the text; replace the key with `[redacted]` in
  every string that leaves the client.
- **Cancellation first.** Wherever the client catches an error to map it to
  `.transport`, it first checks `Task.isCancelled` and throws
  `CancellationError`. AsyncHTTPClient may surface a cancel as
  `HTTPClientError.cancelled`.
- `AnthropicError.userMessage`: the provider's message for `.rejected` and
  `.streamError`; a fixed sentence for `.refused`, `.transport` and
  `.invalid`. It never contains the key.
- `AnthropicError` gets `CustomStringConvertible` and
  `CustomDebugStringConvertible` so `String(reflecting:)` prints no more
  than `userMessage`.
- Confirm `.seconds(…)` type-checks with only `import AsyncHTTPClient`; if
  not, follow ADR 0074 decision 2 (add the `NIOCore` product) and say so in
  the PR.
- Verify: `AnthropicMessagesTests`.

**6. Prompts and post context, with their pure tests.**

- `SystemPrompts`: `chat`, `proofread`, `critique`, `brainstorm`, `social`
  (Prose's `social_media_chat`), copied from
  `app/services/ai/system_prompts.rb` character for character. A `<<~`
  heredoc ends with one newline; keep it. `SystemPrompts.prompt(for:
  QuickAction?, context:)` picks; `nil` picks `chat`.
- `PostContext.text(title:subtitle:category:tags:status:body:titleOverride:subtitleOverride:)`
  takes values, not a database, so its tests are pure. Rules, from
  `post_context_builder.rb`:
  - Overrides apply only when at least one is non-blank
    (`title_override.present? || subtitle_override.present?`). Then the
    title is the override if one was sent, **even an empty string**, else
    the post's; the same for the subtitle.
  - Lines, joined with `\n`: `Title: …`; `Subtitle: …` only when non-blank;
    `Category: <name>` only with a category; `Tags: a, b` only with tags,
    in `tagIDs` order; `Status: <raw value>`; an empty line; `Content:`;
    the body text.
  - Body text: walk `CanonicalHTML.parse(post.bodyHTML.value)`. A text node
    gives its text with entities decoded (check what `CanonicalHTML` gives;
    `PlainText.swift` shows the idiom). An element in `p div h1 h2 h3 h4 h5
    h6 blockquote ul ol li br hr figure pre` gives `"\n" + children + "\n"`;
    any other gives its children. Then runs of three or more `\n` become
    two, and the ends are stripped. This is **not** `PlainText.from`
    (Action Text's rules); do not reuse it.
  - Truncate at 50,000 as Rails' `truncate` does: longer than 50,000 →
    the first 49,997 plus `...`. Count Unicode scalars, as Ruby does.
- Verify: `AiSystemPromptsTests`, `AiPostContextTests`.

**7. `AnthropicSettings` and the job.**

- `AiResponseJob` as in ADR 0074's listing, with these points made exact:
  - Payload: `chatID`, `userMessageID`, `quickAction`, `titleOverride`,
    `subtitleOverride`. Nothing else. `static var maxAttempts: Int { 1 }`.
  - Order: find the chat; if a message with this `replyToID` exists,
    broadcast the `replace` and return; read the key (`nil` or blank:
    return); broadcast the placeholder; build the request; stream.
  - Await sequentially. **No `async let`** in `perform` or in the request
    builder: an early return before several `async let`s crashes Swift 6.2
    on Linux.
  - Each `text_delta`: `full += text`, then
    `streams.broadcast(to: .chat(chat.id), .append(chat.streamingContentID, text: text))`.
  - On any error, check `Task.isCancelled` **first** and throw
    `CancellationError`; only then turn an `AnthropicError` into the error
    box (`.replace(chat.streamingMessageID, AdminAiError(message:))`) and
    return. Nothing is stored.
  - A blank `full` after a normal stop: the error box (interpretation 6).
  - Otherwise create the assistant message with `replyToID`, then replace
    the placeholder with `AdminAiMessage`.
  - A Mongo failure throws and parks the job, as ADR 0074 says.
- **Broadcast components must not read `Current.*`.** A job has no
  `RequestScope`, and reading an unset `RequestLocal` traps the process.
  `AdminAiMessage`, `AdminAiAssistantStreaming` and `AdminAiError` take
  everything as props.
- `MessagesRequest.chat(…)`: `model` is `settings.chatModel`, `max_tokens`
  is `settings.maxTokens`, `system` is the picked prompt over the post
  context, `messages` per interpretation 5 (sort by `createdAt`, then
  `id.hexString` for a tie). Settings come from `SiteSetting.current(on:)`.
- Register the job. Set the client timeouts
  (`app.http.client.configuration.timeout = .init(connect: .seconds(10), read: .seconds(60))`)
  as the first statement of `configureServices`, before anything can touch
  the shared client.
- Verify: `AiResponseJobTests`.

**8. Routes, filter, controllers.**

- `adminPostAiMessages = NestedResource("ai/messages", under: adminPosts, create: Admin.AiMessagesController.create)`
  and `adminPostAiConversation = NestedResource("ai/conversation", under:
  adminPosts, create: Admin.AiConversationsController.create)`.
- In `Routes.body`, inside `Group(before: RequireAuthentication(),
  LoadAdminLayout())` and **not** inside a `RequireAdmin` group (writers
  chat): `Group(before: RequireAIConfigured()) { adminPostAiMessages;
  adminPostAiConversation }`. They sit under `StartFormToken`, so the form
  token applies.
- `RequireAIConfigured`: unless `req.application.integrationKeys.anthropic`,
  set `req.flash.alert = "Set ANTHROPIC_API_KEY in the environment to enable
  AI features."` and `throw Abort.redirect(to:
  Routes.adminSettings.editPath())` (the shape of `RequireAdmin`).
- `AiMessagesController.create(req, slug)`:
  1. `Post.editable(by: Current.user.value).find(\.slug, slug, on:)` (404).
  2. Decode `content`, `quickAction`, `title`, `subtitle` as optional
     strings. Trim `content`; blank → `throw Abort(.unprocessableEntity)`.
  3. `Chat.current`, create the user `Message`, enqueue `AiResponseJob`.
  4. `.stream(.remove("ai-empty-state"), .append("ai-messages",
     AdminAiMessage(message:)), orRedirect: Routes.adminPosts.editPath(slug))`.
- `AiConversationsController.create(req, slug)`: find the post the same
  way, `Chat.start`, sign `Routes.adminStreams.subscription(to: .chat(new.id),
  on: req)`, answer `.stream(.replace("ai-conversation",
  AdminAiConversation(messages: [], updates:)), orRedirect: editPath)`.
- Update the three exact-list pins (write routes, job names).
- Verify: `AiChatRequestTests`.

**9. Views and the editor.**

- `Admin.AiPanel` (a struct beside the controller): `messages`, `updates:
  StreamSubscription`, `messagesPath`, `conversationPath`.
- `renderEdit`: when `integrationKeys.anthropic`, `Chat.current` (this
  creates the chat on a GET, as Prose's `set_chat` does), load its
  messages, sign the subscription, pass `ai:`; otherwise `ai: nil`.
  Sequential awaits.
- `edit.html`: `ai: Admin.AiPanel?`. With it: an "AI Assistant" tab button
  first (`data-tab="ai"`) and `<AdminAiPanel>`; the layout gets
  `activeTab: ai == nil ? "settings" : "ai"`. Without it the page is
  byte-for-byte what it is today.
- `ai_panel.html`, from `_editor_panel.html.erb:63-118`: the tab content
  `div` carries `data-controller="ai-chat"`,
  `data-ai-chat-url-value={ messagesPath }`,
  `data-autosave-rebase="data-ai-chat-url-value"` and
  `data-action="editor-drawer:tab-shown@window->ai-chat#tabShown"` (the
  drawer dispatches on its panel, an ancestor here, so the listener is on
  `window`). Inside: the four quick-action buttons; the "New AI
  conversation" `<form method="post">` to `conversationPath` with
  `{ context.csrfTokenField }` and `data-autosave-rebase="action"`; the
  scroll container (`id="ai-messages-container"`, the `messagesContainer`
  target) holding `<AdminAiConversation>`; the textarea and send button.
  Strings from `config/locales/en.yml:333-346`.
- `ai_conversation.html`: `<div id="ai-conversation">`,
  `<TurboStreamSource subscription={ updates } />`, `<div
  id="ai-messages">` with the messages, and `#ai-empty-state` when there
  are none.
- `ai_message.html` (`_message.html.erb`): `id={ message.domID }`
  (`message_<hex>`), Prose's classes by role,
  `data-controller="markdown-render"`,
  `data-markdown-render-raw-value={ message.content }`, and the content as
  escaped text.
- `ai_assistant_streaming.html` (`_assistant_streaming.html.erb`): the same
  ids, built from `chat.streamingMessageID` and `chat.streamingContentID`.
- `ai_error.html`: `<div class="rounded-lg bg-red-50 p-3 text-sm
  text-red-700">AI error: { message }</div>`.
- Scripts: `streaming_markdown_controller.js` and
  `markdown_render_controller.js` copied unchanged.
  `ai_chat_controller.js` with these port changes, each commented: the URL
  comes from `urlValue`, not a slug; the body keys are `content`,
  `quickAction`, `title`, `subtitle`; the editor fields are `[name='title']`
  and `[name='subtitle']`; `clearConversation` is gone (the form does it).
- Update the importmap pin, the view tests' `ai: nil` and the layout
  tests' `activeTab:`.
- Verify: `AiChatRequestTests`' page cases; the existing posts, pages and
  newsletter view suites unchanged in output.

**10. Deploy and docs.** `compose.yaml`, `.env.example`,
`ProductionSettingsTests`, `README.md`.

**11. Keep other suites off a developer's key.** With
`ANTHROPIC_API_KEY` exported or in `.env`, every suite that loads a post's
edit page would now render the AI panel and create chats.

- If `Tests/AppTests/Support/TestServices.swift` exists (it arrives with
  PR #60): add `configureIntegrationKeys(app) { _ in nil }` to
  `configureTestServices`.
- If not: add that line to `AdminPostsTestDatabase.withApp` and to any
  other helper whose suites `GET` a post edit page (grep `"/edit"` under
  `Tests/AppTests`).
- `AiChatTestDatabase.withApp` opts in: `configureIntegrationKeys(app) {
  ["ANTHROPIC_API_KEY": key][$0] }`, `app.anthropic = AnthropicSettings(baseURL:
  stub.url, apiKey: { key })`.
- **prose-swift #563's helpers.** If `origin/master` has changed
  `SiteTestDatabase.withApp` (emptying collections instead of dropping) or
  added a pin test that requires Mongo suites to carry a suite trait when
  step 0 runs, model `AiChatTestDatabase` on the then-current
  `AdminPostsTestDatabase` and give `AiChatTests` that trait. One Mongo
  suite and one database (`prose_swift_ai_chat_test`) on purpose: #563 is
  about the number of test databases.

**12. Gate.**

- `swift format --in-place --recursive app Tests`, then `bin/check` through
  the gate wrapper. Read the output: **no Mongo suite may skip.**
- `git diff --exit-code Package.resolved`.
- Linux: the full test suite in `swift:6.2-noble` on the container's own
  filesystem, with `libvips-tools` installed and a Mongo it can reach.
- `bin/demo-m1`.
- The manual checks below, by the owner, with a real key.

**13. PRs.** prose-swift PR (body: the gate results, the manual-check
record, the interpretations above, the shared files touched). Then the
cumulus PR: this plan, the ticked ledger box with the prose-swift PR
number, `Closes #466`.

## Test Strategy

Swift Testing throughout. Mongo tests run against a real MongoDB and skip
only when it is absent; the gate requires that none skips. **No test calls
Anthropic.** The provider is `AnthropicStub`: a second Vapor `Application`
on `127.0.0.1`, port 0, modelled on `Support/WebhookReceiver.swift`. It
records each request's method, path, headers and body, and answers a
script: a status, then steps `write(bytes)`, `pause`, `stall` (waits until
the test releases it), `end`, or `drop` (`.error`, which closes the
connection). The body is `Response(body: .init(asyncStream:))`.

Fixtures (`Tests/AppTests/Fixtures/anthropic/`) are transcribed from the
event shapes in Anthropic's streaming guide, not recorded from a live call;
the README there says so and gives the retrieval date. `answer.sse` has
`message_start`, a thinking block (`thinking_delta`, `signature_delta`), a
`ping`, an unknown event type, three `text_delta`s, `message_delta` with
`stop_reason: "end_turn"`, and `message_stop`.

**`ServerSentEventParserTests`** (pure; ADR 0074 decision 3's list). Every
case feeds the fixture split at every byte offset and in one-byte buffers,
and expects the same events: LF, CRLF, a lone CR, CRLF split across
buffers; two `data:` lines joined with `\n`; `data:x` equals `data: x`; "é"
and an emoji split inside the sequence; a `: keep-alive` comment; a BOM; an
event cut off at end of stream is dropped; a line over `maxLineBytes`
throws `.invalid`.

**`AnthropicMessagesTests`** (stub, no Mongo; its own `HTTPClient` with
`read: .milliseconds(200)`, shut down by the test). ADR 0074 decision 7's
eight: the request; the recorded answer; `event: error` mid-stream; 429 and
400 with Anthropic's body; refusal; a stall and an early close; cancellation
mid-stream; redaction with a `.trace` `RecordingLog`.

**`AiSystemPromptsTests`**, **`AiPostContextTests`**, **`AiModelListTests`**
(pure).

**`AiChatTests`** (Mongo, serialized, `prose_swift_ai_chat_test`), with
`streams.record(.chat(chat.id))` and `queue.performEnqueued()` for the job.

### Acceptance criteria → proof

| # | Criterion | Proof |
|---|---|---|
| 1 | Routes find the post through `Post.editable(by:)`; a writer gets 404 on another's post, no chat, no job | `AiChatRequestTests.writerCannotChatOnAnothersPost`: both routes, with a valid token, answer 404; `Chat.count == 0`; `enqueued(AiResponseJob.self)` is empty. Paired with `writerChatsOnOwnPost` (200 stream, one job) so the 404 is not the token's 422 |
| 2 | `Chat` and `Message` models and the index; one conversation type | `AiChatTests.declarations`: `Chat.indexes` and `Message.indexes` descriptions; `Chat.ConversationType.allCases == [.chat]`; a round trip of each model |
| 3 | The newest chat is current; "Clear conversation" starts a new one and the panel shows it empty | `AiChatTests.newestChatIsCurrent` (three chats with explicit `createdAt`; another user's and another post's newer chats are not picked). `AiChatRequestTests.clearStartsAnEmptyConversation`: a chat with messages; `POST …/ai/conversation` with a Turbo `Accept` answers one `replace` of `ai-conversation` holding `ai-empty-state`, a `<turbo-stream-source src="/admin/streams?s=`, and no `message_`; two chats exist; the next `GET …/edit` shows no old message; the next sent message's job carries the new chat's id. `clearRedirectsWithoutTurbo`: 303 to the edit page |
| 4 | Model id from settings, validated against the configured list; a stored id not in the list falls back | `AiModelListTests`: `chatModel` for a listed id, a retired id, an unknown id and a blank; the rule accepts listed and retired ids and refuses `gpt-4`; the default document stores `defaultAIModel`; `aiModels` holds none of Prose's 2025 ids. `AdminSettingsTests`: the select offers exactly `aiModels`. `AiResponseJobTests.requestCarriesSettings` sees the fallback id in the stub's body for a site storing a retired id |
| 5 | The request sends `model`, `max_tokens`, the system prompt and the history, and no sampling parameters | `AnthropicMessagesTests.request` (client level): method, path, the three headers, body keys exactly `model, max_tokens, system, messages, stream`. `AiResponseJobTests.requestCarriesSettings` (job level): `max_tokens` is the stored value, and 4096 when `aiMaxTokens` is nil; `system` equals the prompt over the context; `messages` is the history per interpretation 5 (an earlier exchange, the answered message last, a later message absent) |
| 6 | Quick actions pick their prompts; anything else picks `chat`; text verbatim | `AiSystemPromptsTests`: one case per action comparing the whole string with a literal copied from the Ruby file, and `QuickAction(param:)` for `"seo"`, `"image_prompt"`, `""`, `nil` and `"PROOFREAD"` giving `nil` → `chat`. `AiChatRequestTests.quickActionReachesTheJob` |
| 7 | Post context matches `PostContextBuilder` | `AiPostContextTests`: full post; no subtitle, category or tags; overrides win; an empty title override with a subtitle override prints `Title: `; both overrides blank uses the post's; block-aware text for each block element, `br`, nested lists, an inline element, entities, a comment; 50,000 exactly (unchanged) and 50,001 (49,997 + `...`); an emoji counted by scalars |
| 8 | Only `text_delta` text is appended | `AnthropicMessagesTests.recordedAnswer` (`onText` gets exactly the three deltas). `AiResponseJobTests.streamsOnlyTextDeltas`: the recording is one `append` to `ai-messages`, three `append`s to `ai-streaming-content-<id>` with the delta texts, one `replace` |
| 9 | `<img src=x onerror=alert(1)>` reaches the page as text | `AiResponseJobTests.chunkIsEscaped`: the chunk's broadcast html contains `&lt;img` and no `<img`; the final `replace` has the text escaped in both the attribute and the body |
| 10 | Only the assistant message is stored; the placeholder is replaced by it | `AiResponseJobTests.storesOnlyTheAnswer`: the chat's messages are the user message and one assistant message whose content is the joined deltas and whose `replyToID` is the user message; no message holds the system prompt; the last broadcast is a `replace` of `ai-streaming-message-<id>` containing `message_<hex>` |
| 11 | HTTP error, mid-stream `error`, refusal, dropped connection → error box; partial answer not stored | `AiResponseJobTests.errorBox`, parameterised over four stub scripts (400 with Anthropic's JSON; text then `event: error`; `stop_reason: "refusal"`; text then `drop`): the last broadcast replaces the placeholder with `AI error: `, escaped (the 400's message contains `<b>`); no assistant message; `performEnqueued` does not throw; the queue holds no failed job. `emptyAnswerIsAnErrorBox` for interpretation 6 |
| 12 | The key never appears in logs, payloads or error text | `AiResponseJobTests.payloadHoldsNoSecret`: the job's encoded keys are exactly the five; `enqueued(AiResponseJob.self)` after a request, printed with `String(reflecting:)`, lacks the key. `keyStaysOutOfLogsAndErrors`: a `.trace` `RecordingLog` on the app across a successful job and a 400 whose body echoes the key: no log text and no broadcast html contains it. `AnthropicMessagesTests.redaction` and `controlCharacterKeyIsRefused` |
| 13a | Blank content is 422 and enqueues nothing | `AiChatRequestTests.blankContentIsRefused` (`""`, spaces, a newline, absent): 422, no message, no chat, no job |
| 13b | Key unset: boots, no AI panel, routes redirect with the alert, settings say "Not configured" | `AiChatRequestTests.withoutAKey` (the app configured with no key): the edit page has no `data-tab="ai"`, no `ai-chat` and no `turbo-stream-source`, and `Chat.count == 0`; both routes answer 303 to `/admin/settings/edit`; the next page shows the alert naming `ANTHROPIC_API_KEY`; nothing is stored or enqueued. Boot without the key: every existing suite. "Not configured": existing `AdminSettingsTests` |
| 13c | The form token applies | `AiChatRequestTests.formTokenApplies`: both routes without a token answer 422 and write nothing; with `X-CSRF-Token` they succeed |
| 14 | A real key streams an answer into the panel without a reload | Manual check M1 |
| ADR | `maxAttempts = 1`; a shutdown-cancelled job reruns without a second answer | `AiResponseJobTests.cancelledJobRerunsWithoutASecondAnswer`, below, and manual check M3 |
| ADR | Unique `replyToID` | In the same test: a second `Message` with the same `replyToID` throws and the count stays 1 |
| ADR | Ping interval measured | Manual check M2 |

Also: `AiChatTests.destroyingAPostDeletesItsChats`; `AiChatRequestTests`
cases for the edit page with a key (tab first, `activeTab` is `ai`, stored
messages in order, the source element, the rebase attributes) and for the
stream answer to a sent message (`remove` of `ai-empty-state`, then
`append` to `ai-messages`); a script test in the idiom of
`HandlesTests` (the importmap key and the file's field names).

### The rerun test

prose-swift cannot produce a real shutdown release: `JobContext`'s init and
the worker are `package`, and `performEnqueued` runs without a worker, so a
cancelled job on its only attempt is parked as failed, not released. The
release itself is Cumulus's, tested in CumulusQueueTests. What #466 owns is
that running the same payload again is safe, so the test does this:

1. The stub answers `message_start`, one `text_delta`, then stalls.
2. `performEnqueued()` runs in a `Task`. The test polls the recording until
   the chunk's `append` is there (bounded: fail after 5 s), then cancels
   the task. The task's result is a `CancellationError`. No assistant
   message exists and the recording has no `replace` (no error box).
3. The stub now answers `answer.sse`. The same payload is enqueued again
   and drained: one assistant message; the stub has seen two requests.
4. The same payload a third time: the stub still has two requests; the
   recording gains one `replace`; still one assistant message.
5. Creating a second `Message` with that `replyToID` throws.

### Manual checks (the owner, recorded in the prose-swift PR)

A real `ANTHROPIC_API_KEY` in the shell or the git-ignored `.env`, never in
a commit, a log excerpt or the PR.

- **M1.** `cumulus dev`, edit a seeded post, open the AI tab, ask a
  question: the answer streams in and becomes a rendered message with no
  reload. Use each quick action once.
- **M2.** Measure the ping gap (ADR 0074 decision 4). Ask for a long answer
  on the configured model, and separately time the raw stream:
  `curl -sN https://api.anthropic.com/v1/messages -H "x-api-key: $ANTHROPIC_API_KEY" -H "anthropic-version: 2026-10-21" -H "content-type: application/json" -d '{"model":"claude-opus-5-5","max_tokens":4096,"stream":true,"messages":[…]}' | while IFS= read -r line; do printf '%s %s\n' "$(date +%s)" "$line"; done`.
  Record the longest gap between any two lines and between `ping`s. If a
  gap passes 60 s or the job shows a read timeout, raise `read` in
  `configure.swift` and record the number. ADR 0074 asks for the measured
  gap to be recorded in it: the cumulus PR appends a dated amendment note
  there only in that case; otherwise the PR body carries the figure.
- **M3.** Start a long answer under `App serve`, stop the server while it
  streams, start it again: the question is answered once, and the page
  shows one answer after reconnecting.
- **M4.** "New AI conversation", then ask again: the panel empties and the
  new answer streams in (proves the replaced stream source connected).
- **M5.** Ask the model to reply with exactly
  `<img src=x onerror=alert(1)>`: it shows as text, during the stream and
  after.
- **M6.** Without the key: no AI tab; settings say "Not configured".

### Existing tests that change, and why none is a regression

- `SiteSettingValidationTests`, `AdminSettingsTests`: they use Prose's 2025
  ids as valid values and as the default. Criterion 4 replaces the list.
- `AdminPostsTests.onlyThePostsRoutesWrite`,
  `PublishScheduledPostsJobTests` (job names), `AppTests` (importmap keys):
  exact lists that every new write route, job and script extends.
- `AdminPostsViewTests`, `AdminPostsFormTests`, `AdminEditorLayoutTests`: a
  new prop each; rendered output for `ai: nil` and `activeTab: "settings"`
  is unchanged, so no whole-document pin moves. If one does, the template
  added whitespace: fix the template, not the pin.

## Non-Goals

- **Any change to Cumulus**, including `TurboStream.remove` (gap G1, its own
  issue and PR) and any streaming seam (ADR 0074 rejects it).
- **A workaround for G1** in app code or JavaScript.
- A Swift Anthropic SDK, or any dependency. The manifest does not change.
- `temperature`, `top_p`, `top_k`, `thinking`, `effort`, tools, prompt
  caching, token counting or usage columns (decision 3 drops ruby_llm's).
- A model list read from the environment, or an admin UI to edit it.
- The six unreachable conversation types, the `seo`, JSON `social_media`
  and `image_prompt` prompts, and `content_override`.
- The standalone conversation page.
- Featured images, `suggest_prompt`, the `post_<id>_ai_image` stream and
  the Gemini and OpenAI keys (#467). Do not add `.aiImage` to `StreamName`.
- Storing or editing the key in settings.
- A dedicated `HTTPClient` for Anthropic, a retry, a reconnect, a total
  deadline, or coalescing chunks.
- Replay of missed broadcasts for a tab that connects late.
- Moving "New AI conversation" into the shared drawer header.
- Changing `PlainText.from`, the autosave script or the drawer script.
- Rate-limiting chat requests (Prose has none).
- Editing ADR 0074 or 0071, except M2's amendment note if the timeout moves.

## Risks

- **G1 is a hard prerequisite.** Nothing in steps 8 and 9 compiles without
  `.remove`.
- **PR #60 (#458) is open and owns the streams route.** Whichever lands
  second rebases. Step 1 keeps the shared lines identical. #60 also brings
  `configureTestServices` and edits the same three exact-list pins.
- **#463 runs in parallel** and edits `routes.swift`, `configure.swift`,
  `README.md` and the exact-list pins. Shared files are marked above.
- **The shared cumulus checkout is not on `master`.** It has what this port
  needs today, but confirm in step 0 rather than assume.
- **Cancelling `performEnqueued`.** The rerun test cancels a task that then
  writes the job's failure to Mongo. The driver ignores cancellation, so
  the write should complete; if the test hangs there, drive the first run
  through a stub `drop` plus an explicit check that a cancelled client call
  throws `CancellationError` (already in `AnthropicMessagesTests`), and say
  so in the PR.
- **Thinking and `max_tokens`.** Opus 5.5 always thinks, and thinking
  counts against `max_tokens`. With the default 4096 a hard question may
  end with little or no text. Interpretation 6 covers the empty case; M1
  should include one demanding prompt. Raising the default is the owner's
  call, not this port's.
- **A failed turn leaves two user messages in a row** in the history. The
  Messages API combines consecutive same-role turns; M1 should ask again
  after a forced error to confirm.
- **Stale tabs.** With the newest chat winning, a tab opened before another
  tab cleared the conversation sends into the newer chat but listens to
  the older stream, so its answer shows only after a reload.
- **A writer with AI off** is redirected to settings, which is admin-only,
  and lands on the dashboard with "not authorized" instead of the AI alert.
  Prose does the same.
- **Replacing a `<turbo-stream-source>` by stream** (interpretation 4) is
  only provable in a browser: M4. If it fails, fall back to the 303 for
  every request and record it.
- **Model ids and the API version go stale.** They were read from public
  docs on 2026-12-17. A wrong id shows in M1 as a `not_found_error` box.
- **A developer's own key changes other suites** unless step 11 is done.
- **Swift 6.2 on Linux:** no `async let` after an early return; the Linux
  run in step 12 is what catches a slip.
- **`read: 60 s` is client-wide** (SendGrid, Stripe, ActivityPub share the
  client). ADR 0074 accepted that; M2 is the check.

## Complexity Assessment

high — a hand-written streaming HTTP client and byte-level SSE parser, a
non-idempotent job with cancellation and rerun rules, a broadcast-driven
editor panel, two new models, a settings-list change that touches stored
data, and a dozen shared pins, all blocked behind one small framework gap.

## Amendment 1: review fixes (2026-12-17)

The owner chose to fix the review's Should Fix and all four nits before the
Linux rerun (review: nwwatson/prose-swift#72, comment 7828361584). This is a
build re-run on branch `issue-466-ai-chat` in `../prose-swift-466`, on top
of `f8eb581`. Nothing else in the plan changes. One commit per item, in this
order; each commit adds or updates its test first.

### R1. Log every AI failure, with the redacted detail (Should Fix)

- `AnthropicError` (`app/services/AI/AnthropicMessages.swift`):
  `description` stays `userMessage` (it is what an error box or a generic
  `"\(error)"` shows). `debugDescription` becomes the operator's line: the
  case name plus its already-redacted payload, e.g.
  `transport: <detail>`, `invalid: <detail>`,
  `rejected: HTTP 400 invalid_request_error: <message>`,
  `streamError: overloaded_error: <message>`, `refused`. Every string it
  shows was redacted at construction; it adds none of its own.
- `AiResponseJob.perform`:
  - In the `catch` for `AnthropicError`, before the error box broadcast:
    `job.logger.warning("AI answer failed", metadata: ["chat": "\(chat.id)", "error": "\(String(reflecting: failure))"])`.
  - The empty-answer path logs a warning too (`"AI answer had no text"`,
    with the chat id).
  - The missing-key return (`guard let key …`) logs
    `job.logger.warning("ANTHROPIC_API_KEY is not set; the question is left unanswered", metadata: ["chat": …])`.
    It still broadcasts nothing (unchanged behaviour: the panel only shows
    when a key is configured, so this is the key-removed-between-enqueue-
    and-run case).
  - Cancellation logs nothing (the queue re-runs it).
- Tests (`AiResponseJobTests`, extending the existing capturing-logger
  test at `:259-320`): a transport failure, a 400 rejection and a missing
  key each produce exactly one `.warning` record, with the chat id in its
  metadata and the redacted detail in the error metadata; no record at any
  level contains the stub's key. A successful run logs no warning.

### R2. Say why an empty title or subtitle never arrives (nit)

`app/controllers/admin/AiMessagesController.swift:43`: a one-line comment
where `input.title`/`input.subtitle` are passed: `req.form` reads an empty
field as nil, so a cleared title or subtitle is not an override; autosave
stores it within seconds. `PostContext`'s "an empty override wins" rule and
its tests stay (they document the builder's contract); the comment says the
route cannot reach it. No behaviour change, no test change.

### R3. `customMirror` on `AnthropicError` (nit, ADR 0074 decision 6)

`AnthropicError: CustomReflectable` with
`customMirror` = `Mirror(self, children: ["detail": debugDescription], displayStyle: .enum)`,
so `dump(error)` and `Mirror(reflecting:)` show only the redacted line, never
the associated values directly. Test in `AnthropicMessagesTests`: an error
produced by the stub path whose raw cause contained the key — `dump` output,
`String(reflecting:)` and `"\(error)"` contain no key, and `dump` shows the
redacted detail.

### R4. Find the SSE field colon on bytes (nit)

`app/services/AI/ServerSentEvents.swift:91-97` (`endLine`): detect the
comment line (`bytes.first == 0x3A`), split field and value at the first
byte `0x3A`, and drop one leading byte `0x20` from the value, all on the
byte slice; decode field and value to `String` separately afterwards. This
matches the WHATWG algorithm, which works on code points (an ASCII colon is
one byte in UTF-8, so the byte split is exact). Test in
`ServerSentEventParserTests`: `data:\u{301}x\n\n` dispatches one event whose
data is `"\u{301}x"`; `data: \u{301}x` drops only the space;
`:\u{301}comment` is a comment.

### R5. Build the request before the placeholder (nit)

`AiResponseJob.perform`: move `SiteSetting.current` and
`MessagesRequest.chat(…)` above the
`.append("ai-messages", AdminAiAssistantStreaming(chat:))` broadcast, as
Prose builds the context first. If building throws (post deleted
meanwhile), nothing has been broadcast. Test: delete the post after
enqueue, run the job, expect the error to propagate as before and
`RenderedTurboStreams` on the chat's stream to hold no broadcast at all.
Existing ordering tests (placeholder, then chunks, then replace) still pass
unchanged.

### Gate for the amendment

Format lint, then the six AI suites against `mongo-466` (port 27051), then
the full macOS `bin/check` (gated), then the Linux rerun when the
coordinator gives the slot.
