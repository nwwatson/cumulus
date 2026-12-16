---
title: "Port: AI chat per post — Anthropic Messages API streamed over the `chat_<id>` broadcast"
labels: [complexity:high, area:port, kind:feature]
depends_on: [06-design-streaming-http, 13-core-websocket-turbo-streams, 20-port-site-settings-admin]
---
## Milestone & why now
M5, track E, kept (owner decision 1, 2026-12-15). prose-swift has no AI
code: no `Chat`, no editor panel.

**Keys from the environment (owner decision 5, 2026-12-15).** The Claude
key is `ANTHROPIC_API_KEY`, not an encrypted `SiteSetting` field as in
Prose (`site_setting/ai_configuration.rb:20`). "AI configured" means
`ANTHROPIC_API_KEY` is set and non-empty, Prose's `ai_configured?`
(`:29-31`) over the environment. The key is optional: the app boots
without it, and AI is off. This draft still depends on 20 for the
non-secret settings it reads: `ai_model` and `ai_max_tokens`.

Prose's behaviour:
- **Models** (`app/models/chat.rb`, `message.rb`, `db/structure.sql:88,102`):
  `Chat` belongs to a post and a user, with `conversation_type` validated
  in seven values (`chat.rb:7`: chat, proofread, critique, brainstorm,
  seo, social, image). `Message` has role and content plus ruby_llm's
  token columns, which are not ported (decision 3).
- **What the UI reaches.** The editor panel only ever uses type `chat`
  (`admin/posts_controller.rb:68`, `ai_chat_controller.js:43-57` sends no
  `conversation_type`). Four quick-action buttons
  (`_editor_panel.html.erb:66-79`: proofread, critique, brainstorm,
  social) send `quick_action`, which picks the system prompt
  (`ai_response_job.rb:81-91`). No page links the other six types
  (`ai_conversation_path` has no caller in a view); `seo` has no button
  and `SystemPrompts.social_media` (JSON) has no caller.
- **Prompts** (`app/services/ai/system_prompts.rb`): chat, proofread,
  critique, brainstorm, seo, social_media_chat, image_prompt, each
  wrapping `PostContextBuilder` output (`post_context_builder.rb`: title,
  subtitle, category, tags, status, plain-text body truncated to 50,000
  characters). The editor sends the unsaved title and subtitle as
  overrides (`ai_chat_controller.js:48-51`).
- **Request flow** (`admin/ai/messages_controller.rb:4-33`): blank content
  is 422; the user message is stored; `AiResponseJob` is enqueued; the
  stream answer removes `ai-empty-state` and appends the user message.
- **The job** (`ai_response_job.rb`): broadcasts a streaming placeholder
  to `chat_<id>`, replays the stored history, streams the answer appending
  each chunk to `ai-streaming-content-<id>`, stores the assistant message
  only, then replaces the placeholder with the rendered message. A
  provider error replaces it with an escaped error box (`:49-55`).
- **Client** (`ai/client.rb`): ruby_llm with `settings.ai_model_name`.
  `AI_MODELS` hard-codes three 2025 ids (`ai_configuration.rb:4-8`).
  `ai_max_tokens` is validated and editable but never sent
  (`grep` finds it only in the model, settings and the JSON exporter).
- **Guards:** `require_ai_configured` redirects to settings when the
  Claude key is blank (`concerns/ai/configurable.rb:11-15`). Any signed-in
  admin user, writers included, may chat (`admin/ai/base_controller.rb`).

**Prose defects (owner decision 2):**
- **Raw-HTML chunks** (`ai_response_job.rb:32-36`): chunks are broadcast
  with `html:`, so model output is parsed as markup inside the admin page
  before `streaming_markdown_controller.js` reads `textContent`. Model
  output can carry text from the post or a pasted prompt, so this is an
  injection path into an authenticated page. The port fixes it (owner
  decision 2, 2026-12-15).
- **Clear conversation** (`ai_chat_controller.js:75-83`) creates a new
  chat, then `Turbo.visit`s the standalone page, where
  `find_or_create_by!` (`chat.rb:12`, no ordering) returns the oldest chat
  again. The port fixes it (owner decision 2, 2026-12-15): the newest
  chat wins.

## App-developer API
App code. The broadcast spelling is draft 03's; the streaming client is
draft 06's (framework seam or app code):
```swift
struct AiResponseJob: Job {
    var chatID: ObjectID; var content: String; var quickAction: QuickAction?
    var titleOverride: String?; var subtitleOverride: String?

    func perform(_ job: JobContext) async throws {
        let chat = try await Chat.find(\.id, chatID, on: job.db)
        try await job.broadcast(to: chat.streamName, .append("ai-messages", AssistantStreaming(chat: chat)))
        var full = ""
        let key = Environment.get("ANTHROPIC_API_KEY")   // owner decision 5; read here, never in the payload
        for try await text in AnthropicMessages(apiKey: key, model: settings.aiModel).stream(system: prompt, history: history) {
            full += text
            try await job.broadcast(to: chat.streamName, .append("ai-streaming-content-\(chat.id.hexString)", Text(text)))
        }
        // store the assistant message, then .replace the placeholder
    }
}
```

## Rails analogue / deliberate divergence
ruby_llm becomes direct HTTP to `POST /v1/messages` with `stream: true`
(SSE: `content_block_delta` events carrying `text_delta`), headers
`x-api-key` and `anthropic-version`. No Swift Anthropic SDK is assumed;
none is in either graph. Divergences: model ids are configuration, not a
hard-coded list; `ai_max_tokens` is sent as `max_tokens`, which the
Messages API requires; chunks are text, never HTML.

## Acceptance Criteria
- [ ] `Chat` and `Message` models (role, content, timestamps), with an
      index on `(postID, userID, conversationType, createdAt)`.
      `conversationType` is an enum with the one value the UI uses,
      `chat` (there is no Rails data to load).
- [ ] The current chat for (post, user, type) is the **newest**. "Clear
      conversation" creates a new chat and the panel then shows it empty.
      Test (owner decision 2: fix).
- [ ] The model id comes from settings, validated against a list the app
      reads from configuration with a default, not Prose's 2025 ids. A
      stored id no longer in the list falls back to the default. Test.
- [ ] The request sends `model`, `max_tokens` (`ai_max_tokens`, default
      4096), the system prompt and the replayed history, and no sampling
      parameters. Test against a stub server asserting the body and
      headers.
- [ ] Quick actions proofread, critique, brainstorm and social pick their
      prompts; anything else, or none, picks `chat`. The prompt text is
      Prose's, verbatim. Unit tests per action.
- [ ] Post context matches `PostContextBuilder`: overrides win, the body
      is block-aware plain text truncated at 50,000 characters. Unit test.
- [ ] Only `text_delta` text is appended. Thinking deltas, `ping` and
      unknown events are ignored. Test with a recorded SSE fixture.
- [ ] A chunk containing `<img src=x onerror=alert(1)>` reaches the page
      as text: the broadcast HTML contains `&lt;img`. Test (owner decision
      2: fix).
- [ ] Only the assistant message is stored; the system prompt is not.
      The placeholder is replaced by the stored message. Test.
- [ ] An HTTP error, an `error` event mid-stream, `stop_reason: "refusal"`
      or a dropped connection replaces the placeholder with the escaped
      error box; the partial answer is not stored. Tests for each.
- [ ] The API key never appears in logs, job payloads or error text.
      Test that the job payload holds only ids and strings above.
- [ ] Blank content answers 422 and enqueues nothing. With
      `ANTHROPIC_API_KEY` unset, the app boots, the editor shows no AI
      panel (Prose creates no chat, `admin/posts_controller.rb:68`), and
      every AI route redirects to settings with an alert naming
      `ANTHROPIC_API_KEY` (Prose's `add_api_keys` alert,
      `configurable.rb:13`, points at Settings and is reworded); the AI
      section there says "Not configured" (draft 20). The form token
      applies. Tests.
- [ ] Manual check, recorded in the PR: a real key streams an answer
      into the editor panel without a reload.

## Tests
prose-swift `AppTests` against a real Mongo; the provider is a local stub
HTTP server replaying SSE fixtures. No test calls Anthropic.

## Out of scope
- The six unreachable conversation types and the `seo` and JSON
  `social_media` prompts (no caller in Prose).
- ruby_llm's `models` and `tool_calls` tables, message attachments
  (decision 3).
- Featured images (40).
- Storing or editing the key in settings: it is an environment variable
  (owner decision 5).
