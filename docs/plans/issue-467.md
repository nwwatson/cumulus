# Issue #467: Port: AI featured images — suggest a prompt, generate with Gemini or gpt-image, broadcast on `post_<id>_ai_image`

> **O1 decided 2026-12-18:** the owner accepted the recommended model list
> and approved this plan. Criterion 5 and the issue title are amended on
> #467 to match. Step 0's first gate is met.

> **Amended 2026-12-21 (owner approved): one connection per page.** The
> first version gave the modal its own `<TurboStreamSource>`, against ADR
> 0071 ("one connection per page", decision 6). The editor's one
> subscription, in the AI panel, now carries both names; the modal has no
> source. See D9, step 7 and the criterion 9 test.

## Understanding

Add AI featured images to the prose-swift post editor. A "Generate with
AI" button beside the featured-image file input opens a modal. The modal
asks Claude for an image prompt (synchronously, in the request), the user
edits it and clicks Generate, a job asks an image provider for one image,
and the modal shows a preview that arrives over a broadcast stream with
Save, Regenerate and Cancel.

The port fixes one Prose defect (owner decision 2, 2026-12-15): Prose
attaches the generated image to the post inside the job, so Cancel does
not undo it. In the port the job stores the image as a **candidate**; only
Save makes it the featured image, and Cancel discards it.

Keys are environment variables (owner decision 5): `ANTHROPIC_API_KEY`
plus `GEMINI_API_KEY` or `OPENAI_API_KEY`, whichever the selected image
model needs. All optional; without them the button is not rendered and
the routes redirect to settings.

### Where the work happens

- **Code:** prose-swift worktree
  `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-467` (branch
  `issue-467-ai-images`, cut from prose-swift `origin/master` `37de3cc`).
  Every path below that starts `app/`, `Tests/`, `bin/` or is a root file
  is in that worktree.
- **Framework:** prose-swift builds against the shared checkout
  `/Users/nwwatson/Projects/full-stack-vapor/cumulus` (`../cumulus`). Read
  it; never edit, pull or rebuild it. On 2026-12-18 it was at `be97a5d6`,
  14 commits behind cumulus `origin/master` (`f3f1e5af`); `git diff
  be97a5d6 origin/master -- Sources` is empty, so the lag does not matter.
- **Cumulus PR** (branch `automated/issue-467-ai-images-85bffa`): only
  this plan, the ticked box at `docs/issues/m5/README.md:528`
  (`- [ ] #467 (40-port-ai-featured-images)` becomes `- [x] … —
  nwwatson/prose-swift#<PR>`), and `Closes #467`.
- **Rails source:** `/Users/nwwatson/Projects/full-stack-vapor/prose-rails`
  (`c176ff7`), read-only. ruby_llm 1.16.0 is installed at
  `~/.local/share/mise/installs/ruby/3.4.4/lib/ruby/gems/3.4.0/gems/ruby_llm-1.16.0/`.
- **Heavy runs** go through
  `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 467 <cmd>`.

### What Prose does (read from the source, not from the issue)

- **Routes** `config/routes.rb:101-103`: `POST
  /admin/posts/:slug/ai/featured_image` (`create`) and `POST
  …/ai/featured_image/suggest_prompt`.
- **Who:** `Admin::Ai::BaseController` (`base_controller.rb:3-8`) extends
  `Admin::BaseController`, whose only gate is `require_authentication`
  (`admin/base_controller.rb:5`). There is no `require_admin`: every
  signed-in user, writers included, reaches both routes, for any post
  (`Admin::PostScoped#set_post`, `post_scoped.rb:11-13`, is a bare
  `find_by!(slug:)`).
- **Guard** `concerns/ai/configurable.rb:11-24`: `require_ai_configured`
  (Claude key) runs first, then `require_image_ai_configured` (Claude key
  and the image provider's key, `site_setting/ai_configuration.rb:33-41`).
  Both redirect to settings.
- **Suggest** `featured_images_controller.rb:6-30` and
  `ai/image_prompt_suggester.rb:7-13`: `Client.chat.ask(prompt)` where
  `prompt = SystemPrompts.image_prompt(PostContextBuilder.new(post).build)`
  (`system_prompts.rb:120-137`). The prompt is the **user message**; there
  is no system prompt. The answer is `response.content.to_s.strip`. Turbo:
  replace `ai-image-modal-content` with `_image_prompt_form`; a
  `RubyLLM::Error` replaces it with `_featured_image_error`. Non-Turbo:
  redirect to the editor.
- **Generate** `:32-47`: `params[:prompt].to_s.strip`; blank is a bare 422;
  otherwise `GenerateFeaturedImageJob.perform_later(post.id, prompt,
  current_user.id)` and the loader partial.
- **Job** `generate_featured_image_job.rb:4-29`: `Ai::Client.paint`
  (`RubyLLM.paint(prompt, model:)`, default `size: '1024x1024'`,
  `ruby_llm/image.rb:41`), attaches at once (`:10-14`, filename
  `ai-featured-<post id>-<unix time>.png`), broadcasts a replace of
  `ai-image-modal-content` on `post_<id>_ai_image`. `rescue
  RubyLLM::Error` broadcasts the error partial and returns; nothing
  retries (`ApplicationJob` has no `retry_on`).
- **Modal** `admin/posts/_featured_image_modal.html.erb` and
  `_settings_fields.html.erb:96-124`: rendered only when
  `image_ai_configured? && post.persisted?`. The Stimulus controller
  (`ai_image_modal_controller.js`) suggests on `open()`, `regenerate()`
  suggests again, `saveAndClose()` closes and `Turbo.visit`s the page,
  `cancel()` only closes.
- **Texts:** button "Generate with AI"; modal title "Generate Featured
  Image"; "Suggesting a prompt..."; prompt form "AI-Suggested Image
  Prompt", "Generate Image", "Suggest New Prompt", "Cancel"; loader
  "Generating image..." and "This may take a moment."; preview "Generated
  Featured Image", "Save as Featured Image", "Regenerate", "Cancel"; error
  "Image generation error: <message>", "Try Again", "Cancel".
- **Prose's tests** (`test/controllers/admin/ai/featured_images_controller_test.rb`)
  have seven cases: three redirects, enqueue, blank 422, suggest success,
  suggest error. Its job test checks only the queue name.

### Where the issue is wrong or stale

1. **The models are gone (O1, blocking).** Read on 2026-12-18 from the
   providers' public documentation, without a key:
   - `https://ai.google.dev/gemini-api/docs/imagen.md.txt`: "Imagen models
     are shut down … no longer available in the Gemini API."
     `…/docs/deprecations.md.txt` lists all three `imagen-4.0-*-001` ids
     with shutdown 2026-08-17 and replacement `gemini-nano-banana-3`. The
     replacement is not served by `models/<id>:predict`. It is `POST
     /v1beta/interactions`, a different request and response.
   - `https://platform.openai.com/docs/deprecations.md`: `dall-e-3` shut
     down 2026-05-12, `gpt-image-1` 2026-10-23, `gpt-image-1-mini`
     2026-12-01. The image guide says "GPT Image models prior to
     `gpt-image-2` have shut down." Current ids: `gpt-image-2.5-sunburst`,
     `gpt-image-2.5-flare`, `gpt-image-2.6-sunburst`,
     `gpt-image-2.6-flare`. `gpt-image-2` shuts down 2027-02-10.
     `POST /v1/images/generations` and `data[0].b64_json` are unchanged.
   - So criterion 5's Gemini sentence, its `dall-e-3` clause, the title's
     "Imagen", and the manual check ("one image from each provider") have
     no live service behind them. ruby_llm 1.16.0 cannot be the reference
     for the Gemini format any more.
2. **`app/models/Post.swift:29` `featuredImagePath`** no longer exists.
   #450 made it `var featuredImage: Attachment?` (`Post.swift:32`), one of
   `Post.readonlyFields`, written by `save(attachingImage:on:)`
   (`app/models/Post+Write.swift:121-125`).
3. **The sample job does not compile.** There is no `job.storage`, no
   `store(_:contentType:)` and no `job.broadcast(to:)`. The shipped
   spellings are `job.application.cumulus.attachments.store(_:filename:accepting:)`
   (sniffs the type itself) and
   `job.application.cumulus.streams.broadcast(to:_:)` with a `StreamName`.
   These are spelling differences, not gaps.
4. **"Draft 39's client, non-streaming."** `AnthropicMessages`
   (`app/services/AI/AnthropicMessages.swift`) has one call,
   `stream(_:onText:)`, and `MessagesRequest` always encodes `stream:
   true`. See decision D4.
5. **"Draft 10's size cap."** `store(_ bytes:)` has no byte cap; it refuses
   more than 40 megapixels (`AttachmentRefused.tooManyPixels`). The only
   byte cap near it is the posts route's 10 MB upload limit
   (`app/config/admin_posts_routes.swift:24`). See decision D6.
6. **"Sniff as PNG, JPEG or WebP."** `AcceptedTypes.images` also accepts
   GIF. See decision D6.

### Decisions this plan takes

**O1. Owner decision (blocking): which image models.** Recommendation,
following what #466 did for the chat models (`app/config/AIModels.swift`):

- Offer, in this order: `gemini-nano-banana-3` (default; Google's named
  replacement for every Imagen 4 id), `gemini-nano-banana-2.1`,
  `gemini-3.1-flash-image` (all Gemini), `gpt-image-2.6-sunburst`,
  `gpt-image-2.6-flare` (OpenAI).
- Prose's six ids become **retired**: still valid to store (the settings
  rule runs on every whole-document save of `SiteSetting`), not offered by
  the form, and resolved at use to the first current model **of the same
  provider**. A site that stored `gpt-image-1` has an OpenAI key, not a
  Gemini one, so falling back to the global default would turn the
  feature off for it.
- A blank or unknown id resolves to the default, as today.
- The Gemini client is written against the Interactions API from
  Google's documentation. Criterion 5's Gemini sentence is replaced by:
  "posts `{model, input}` to `/v1beta/interactions` with the key in
  `x-goog-api-key`, never in the URL, and decodes the last image block's
  base64 `data`". The `dall-e-3` clause is dropped: no offered model
  answers with a URL, and the client never fetches one.
- The alternative is OpenAI only: drop the Gemini client and leave
  `GEMINI_API_KEY` unread. Smaller, but it drops a provider Prose has.
- Whatever the owner picks, they edit criterion 5 and the title on the
  issue before step 1.

**D1. Where the candidate lives: its own small model.**
`FeaturedImageCandidate` (`featured_image_candidates`): `id`, `postID`,
`userID`, `image: Attachment`, timestamps; `Index(\.postID)`.

- Rejected: a field on `Post`. The editor autosaves the whole post every
  few seconds while the modal is open, so the field would have to join
  `readonlyFields`, and a safe Save would need a conditional update on an
  `Attachment` sub-document, which nothing in the ODM's tests pins.
- Rejected: a signed blob key in the preview form with no record. An
  abandoned image could then never be found and purged.
- **How Save names it safely:** the preview carries the candidate's
  `ObjectID`. Save looks it up with `FeaturedImageCandidate.where(\.id ==
  id, \.postID == post.id)`, where `post` came from
  `Post.editable(by:)`. The client never sends a storage key, and an id
  from another post matches nothing.
- **How Save and Cancel race safely:** `delete(on:)` reports whether it
  removed the document (ADR 0067). Whoever's delete returns `true` owns
  the file; Save then attaches it, Cancel purges it.
- **How an abandoned candidate is purged:** (a) a successful generation
  deletes and purges every other candidate of the post; (b) Cancel (the
  Cancel buttons, the X, the backdrop) deletes and purges every candidate
  of the post; (c) deleting the post does the same. So at rest a post has
  at most one unsaved candidate. There is no recurring sweep. *Owner
  decision, not blocking:* say so if one leftover file per post, until the
  next generation or Cancel, is not acceptable; the fix would be a daily
  job, which this plan leaves out.

**D2. How the image model is chosen: the existing settings field.**
`SiteSetting.imageModel` and its select are already ported
(`app/models/SiteSetting.swift:39`, `app/views/admin/settings/edit.html:306-312`),
as Prose's `image_model` is. No environment variable for the model.

**D3. "Admin-only" (criterion 2) means the admin area, writers included.**
Criterion 1 requires writers to reach the routes on their own posts, Prose
has no `require_admin` here, and #466 took the same reading
(`app/config/routes.swift:171-176`). The routes sit under
`RequireAuthentication` and `LoadAdminLayout`, **not** under
`RequireAdmin`. A writer on another writer's post gets 404 from
`Post.editable(by:)`. Likewise criterion 9's "only for an admin session"
means: the stream route is behind `RequireAuthentication`, and the only
page that signs `post_<id>_ai_image` is the edit page of a post the user
may edit (ADR 0071 decision 6). A staff user replaying another's signed
token is admitted by that ADR's design; this plan does not change it.

**D4. Suggest reuses `AnthropicMessages.stream` and collects the text.**
It is one synchronous call in the request and broadcasts nothing, which is
what "non-streaming" means to the user. On the wire it is still `stream:
true`. This keeps one request path, one error mapping, one redaction rule
and the idle read timeout that bounds a slow answer. A second,
non-streaming call would need its own decode path and tests for no gain.
The prompt is sent as Prose sends it: one `user` turn, no system prompt.
`MessagesRequest.encode` therefore omits `system` when it is empty
(whether the API accepts `"system": ""` was not checked).

**D5. One attempt, and every provider failure is unretryable.**
`GenerateFeaturedImageJob.maxAttempts` is 1 and `ImageGenerationError`
conforms to `UnretryableError`. The job broadcasts the error box, then
throws the error, so the job is kept as failed with its redacted message.
A retry after the error box has been shown would bill a second image and
replace the modal's content minutes later, possibly beside a job the user
started with "Try Again". Criterion 8 asks only that a 4xx is not retried;
this also stops a retry of 5xx and transport failures, as Prose (no
`retry_on`) and `AiResponseJob` do. Shutdown is the exception: a cancelled
run rethrows `CancellationError`, broadcasts nothing, and the queue puts
the job back (ADR 0074 decision 5).

**D6. Size and type.** The decoded image must be at most 10 MB
(`ImageGenerationSettings.maxImageBytes`, the posts route's upload limit:
what cannot be uploaded cannot be generated), and the provider's response
at most 16 MB (base64 of 10 MB plus the JSON around it). `store` refuses
non-images and more than 40 megapixels. The job then refuses GIF by
reading `stored.contentType` and purging. All four end as the error box.

**D7. Tests drain the queue with `performEnqueued()`,** as
`AiResponseJobTests` and every other prose-swift job test does. There is
no inline mode and an app test cannot start a worker.

**D8. Timeouts.** The shared client's idle read timeout is 60 s
(`app/config/configure.swift:25`). An image answer sends no byte until the
image is done, which can take longer. The generator therefore makes its
own `HTTPClient` per generation with `read:
ImageGenerationSettings.readTimeout` (180 s) and shuts it down after, as
`WebhookSender` does (`app/services/webhooks/WebhookSender.swift:93`). The
shared timeout line is not edited. This is reasoned from AsyncHTTPClient's
documentation, not measured.

## Milestone

M5, track E (AI), kept by owner decision 1 (2026-12-15). The Prose need:
Prose's editor generates a featured image from the post
(`Admin::Ai::FeaturedImagesController`, `GenerateFeaturedImageJob`), and
the M5 parity inventory lists it. Ledger row: `docs/issues/m5/README.md:359`,
checkbox at `:528`.

**D9. One subscription carries the chat and the image** (ADR 0071,
decision 6). One helper on `Admin.AiPanel` signs it, so the two callers
cannot drift: `[.chat(chat.id)]`, plus `.postAiImage(post.id)` when
`keys.image(Current.site.value.imageProvider)` is on. Callers:
`AdminPostsController.renderEdit` and `AiConversationsController.create`,
whose answer replaces `#ai-conversation` and the stream source in it. The
image needs `ANTHROPIC_API_KEY` too, so the AI panel is always there when
the modal is. Accepted: a preview broadcast in the moment between the old
source closing and the new one opening is lost, as on a reload.

## ADR Coverage

**No new app-developer-facing API in cumulus.** Everything the port calls
is accepted and built:

- ADR 0071 (broadcasts): `app.cumulus.streams.broadcast(to:_:)`,
  `Routes.adminStreams.subscription(to:on:)`, `<TurboStreamSource>`,
  `streams.record` in tests. Decision 6 is the stream's authorisation.
- ADR 0063: `TurboStream.replace` and `FormOutcome.stream(…, orRedirect:)`.
- ADR 0069 / 0082: `attachments.store(_ bytes:filename:accepting:)` from a
  job, `purge`, `Attachment` as a model field. ADR 0061: readonly
  `featuredImage`, written by `save(attachingImage:on:)`.
- ADR 0067: `delete(on:)` reports removal (the Save/Cancel claim).
- ADR 0040 §5: `UnretryableError`. ADR 0047: `performEnqueued`.
- ADR 0074: outbound HTTP to a provider is app code over AsyncHTTPClient;
  decision 6 (a key only in a header, redacted from every string).
- ADR 0057 / 0064: `Member(of:post:)` with a multi-segment name and
  `NestedResource(_:under:create:destroy:)`.

**Framework gaps: none found.** No cumulus issue is to be filed. If the
implementer hits one (for example `Member(of: adminPosts, …)` not
compiling against a `Resources` that had `acceptingUploads` applied, or a
`destroy` action that cannot answer `.stream`), they stop, file it in
cumulus and wait. They do not work around it in prose-swift.

No ADR is written or amended. The next free ADR number, 0092, stays
unused.

## Files to Touch

All in `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-467` unless
marked cumulus.

**New, app**

- `app/config/ImageModels.swift` — `SiteSetting.imageModels` (moved from
  `SiteSetting+AI.swift`, with O1's list), `defaultImageModel`,
  `retiredImageModels` (Prose's six ids with their providers); the dated
  source note, as `AIModels.swift` has.
- `app/config/ImageGenerationSettings.swift` — `geminiBaseURL`,
  `openAIBaseURL`, `apiKey: @Sendable (SiteSetting.ImageProvider) ->
  String?` (reads `GEMINI_API_KEY` / `OPENAI_API_KEY` when called),
  `readTimeout`, `maxImageBytes`, `maxResponseBytes`;
  `Application.imageGeneration`. Modelled on `AnthropicSettings.swift`.
- `app/config/admin_ai_image_routes.swift` — the three routes (step 6).
- `app/models/FeaturedImageCandidate.swift` — the model of D1, and
  `static func discardAll(for postID:on:purging:)`.
- `app/services/AI/ImageGenerator.swift` — `ImageGenerator` (model,
  provider, key, settings; `generate(prompt:) async throws ->
  GeneratedImage`), `GeneratedImage { data: Data }`, and
  `ImageGenerationError`.
- `app/services/AI/GeminiImages.swift` — the Interactions request and
  response shapes and their decode.
- `app/services/AI/OpenAIImages.swift` — the Images request and response
  shapes and their decode.
- `app/services/AI/ImagePromptSuggester.swift` — builds the
  `MessagesRequest` and collects the answer (D4).
- `app/jobs/GenerateFeaturedImageJob.swift` — the job.
- `app/filters/RequireImageAIConfigured.swift` — the guard.
- `app/controllers/admin/AiFeaturedImagesController.swift` —
  `suggestPrompt`, `create`, `save`, `destroy`, and `Admin.AiImageModal`
  (what the edit page passes the modal: `path: RoutePath`; no
  subscription, D9).
- (Changed, #466's files, D9) `AiMessagesController.swift` (the `AiPanel`
  helper) and `AiConversationsController.swift` (calls it).
- `app/views/components/admin/ai_image_modal.html` —
  backdrop, dialog, initial content.
- `app/views/components/admin/ai_image_suggesting.html` — the initial
  "Suggesting a prompt..." content; also Cancel's answer.
- `app/views/components/admin/ai_image_prompt_form.html`
- `app/views/components/admin/ai_image_loading.html`
- `app/views/components/admin/ai_image_preview.html` — broadcast from the
  job: reads no `Current`, renders no token field.
- `app/views/components/admin/ai_image_error.html` — likewise.
- `app/views/components/admin/ai_image_saved.html` — Save's answer; holds
  the `saved` target the script reacts to.
- `app/javascript/controllers/ai_image_modal_controller.js`

**Changed, app**

- `app/models/SiteSetting+AI.swift` — remove `imageModels` (moved); add
  `imageGenerationModel` (the resolution of O1); `imageProvider` derives
  from it.
- `app/models/SiteSetting.swift:39` — default `imageModel` becomes
  `SiteSetting.defaultImageModel`.
- `app/models/SiteSetting+Validations.swift:88` — accept current and
  retired image ids.
- `app/models/Post+Destroy.swift` — after the chats sweep, discard the
  post's candidates and purge their files; update the doc comment.
- `app/services/AI/SystemPrompts.swift` — add `imagePrompt(_:)`; fix the
  header comment that says it is not ported.
- `app/services/AI/AnthropicMessages.swift` — `MessagesRequest.encode`
  omits `system` when empty (one line and its comment).
- `app/streams/StreamName+Prose.swift` — `static func postAiImage(_ id:
  ObjectID) -> StreamName`, `"post_\(id.hexString)_ai_image"`.
- `app/controllers/admin/AdminPostsController.swift` — `renderEdit`
  builds `AiImageModal?` and passes it.
- `app/views/admin/posts/edit.html` — new prop `aiImage:
  Admin.AiImageModal?`, passed to `AdminPostSettingsFields`.
- `app/views/admin/posts/new.html:9` — passes `aiImage={ nil }`.
- `app/views/components/admin/post_settings_fields.html` — new prop; the
  featured-image block gains the controller attributes, the button and
  the modal, only when `aiImage` is set.
- `app/config/configure.swift` — `FeaturedImageCandidate.self` appended to
  `app.cumulus.models`; `GenerateFeaturedImageJob.self` appended to
  `app.cumulus.queue.jobs`. **Shared file.**
- `app/config/routes.swift` — the routes listed after the
  `RequireAIConfigured` group. **Shared file** (#459's PR 83 edits it).
- `app/config/IntegrationKeys.swift`, `app/filters/RequireAIConfigured.swift`
  — doc comments only, where they say nothing reads the image keys.
- `compose.yaml` — pass `GEMINI_API_KEY` and `OPENAI_API_KEY` to the app,
  as `ANTHROPIC_API_KEY` is at line 63. **Shared file.**
- `.env.example:82-86`, `README.md` (`:536-546`, the secrets table at
  `:1459-1460`, and a short "AI featured images" part under "AI
  assistant") — the keys are now read; the model list; the candidate
  rule. **Shared files.**
- `bin/demo-m1:206` — `EXPECTED` gains `, featured_image_candidates 0` at
  the end.

**New, tests**

- `Tests/AppTests/Support/AiImagesTestDatabase.swift` —
  `prose_swift_ai_images_test`, one `AnthropicStub`, all three keys on.
- `Tests/AppTests/AiImagesTests.swift` — the suite, the models, the
  settings resolution.
- `Tests/AppTests/AiImagesRequestTests.swift` — routes and the edit page.
- `Tests/AppTests/GenerateFeaturedImageJobTests.swift` — the job.
- `Tests/AppTests/ImageGeneratorTests.swift` — the two clients.
- `Tests/AppTests/Fixtures/image-generation/` — `gemini-interaction.json`,
  `gemini-no-image.json`, `gemini-error.json`, `openai-image.json`,
  `openai-url-only.json`, `openai-error.json`, `README.md` (provenance).

**Changed, tests (pins that move; none is a regression)**

- `Tests/AppTests/AdminPostsTests.swift` `onlyThePostsRoutesWrite`
  (`:806`) — four new write rows. **Shared with PR 83.**
- `Tests/AppTests/AppTests.swift` (`:138`) — importmap key
  `controllers/ai_image_modal_controller`. **Shared.**
- `Tests/AppTests/PublishScheduledPostsJobTests.swift:71-75` — the job
  list gains `GenerateFeaturedImageJob.name`; add `cumulus#467` to the
  comment. **Shared.**
- `Tests/AppTests/SeedsTests.swift:31-37` — both seeded lines gain
  `, featured_image_candidates 0`. **Shared.**
- `Tests/AppTests/ProductionSettingsTests.swift:29-31,309-312` —
  `deployOnly` becomes empty; comments.
- `Tests/AppTests/SiteSettingValidationTests.swift:131` — the default
  image model; new cases for retired ids.
- `Tests/AppTests/AdminPostsViewTests.swift:54`,
  `Tests/AppTests/AdminPostsFormTests.swift:62` — `AdminPostsEdit(…)`
  gains `aiImage: nil`.
- `Tests/AppTests/AnthropicMessagesTests.swift` — one case for the omitted
  empty `system`.
- `Tests/AppTests/ModelDeclarationTests.swift` — only if it enumerates
  models; run it and see.

**Cumulus**

- `docs/plans/issue-467.md` — this file.
- `docs/issues/m5/README.md:528` — tick with the prose-swift PR number.

## Order of Operations

0. **Gates. Stop if any fails.**
   - The owner has answered O1 on issue #467 and criterion 5 is edited.
     If the answer differs from the recommendation, the model list and
     the Gemini client below change with it; ask for a plan amendment if
     the answer is "OpenAI only".
   - Re-read the two deprecation pages and the two image guides named in
     "Understanding" (plain `curl`, no key). If an offered id is listed as
     shut down, stop and report.
   - `git -C ../cumulus log -1` is at or after `be97a5d6`; `grep -n
     "public static func replace" ../cumulus/Sources/CumulusView/TurboStream.swift`
     and `grep -n "func delete(on" ../cumulus/Sources/CumulusData/Model+Write.swift`
     both match.
   - `git fetch` prose-swift and rebase on `origin/master`; re-read
     `routes.swift`, `configure.swift` and the pins above, since #459,
     #603, #605, #608 and #614 are in flight.

1. **Models and settings.** Write `ImageModels.swift`; change
   `SiteSetting+AI.swift`, `SiteSetting.swift:39` and the validation.
   `imageGenerationModel`: the stored id when offered; else, when
   retired, the first offered model of that id's provider; else
   `defaultImageModel`. `imageProvider` is that model's provider. Verify:
   `SiteSettingValidationTests` and `AdminSettingsTests` pass after the
   `:131` edit; `imageLineFollowsTheStoredModel` (stores `dall-e-3`) still
   says `OPENAI_API_KEY` with no edit.

2. **Candidate model.** `FeaturedImageCandidate` with a convenience
   `init(postID:userID:image:)` like `Chat`'s. `discardAll(for:on:purging:)`
   loads the post's candidates and, for each whose `delete(on:)` returns
   `true`, purges `image`. Append the model to `app.cumulus.models`; move
   the seeded lines and `bin/demo-m1`'s `EXPECTED`. Call `discardAll`
   from `Post.destroy(on:purging:)`. Verify: `SeedsTests`, and a new case
   that deleting a post removes its candidate and the file.

3. **Provider clients** (`ImageGenerator`, `GeminiImages`, `OpenAIImages`).
   - `ImageGenerationError: Error, UnretryableError, Equatable,
     CustomStringConvertible, CustomDebugStringConvertible,
     CustomReflectable`, shaped like `AnthropicError`: `rejected(status:
     Int, message: String)`, `transport(String)`, `malformed(String)`,
     `noImage`, `tooLarge`, `notAnImage(String)`, `missingKey(String)`.
     `userMessage` is the provider's message for `rejected` and a fixed
     sentence otherwise. `description` is `userMessage` (the queue stores
     `String(describing:)` as the job's `lastError`). The key is replaced
     by `[redacted]` in every string when the error is made, and the
     mirror shows one redacted child (ADR 0074 decision 6).
   - Both clients: refuse a key that is empty or holds a control
     character before any request; make one `HTTPClient` with `connect:
     10 s`, `read: settings.readTimeout`; `execute` with no logger and a
     deadline of `readTimeout`; shut the client down on every path;
     `response.body.collect(upTo: settings.maxResponseBytes)` (past it is
     `.tooLarge`); a non-2xx reads at most 64 KB and takes
     `error.message` when the body is `{"error":{"message": "…"}}`, else
     the body text; a cancelled task throws `CancellationError`, never an
     `ImageGenerationError`.
   - **Gemini:** `POST <geminiBaseURL>/v1beta/interactions`; headers
     `x-goog-api-key: <key>`, `Api-Revision: 2026-05-20`, `content-type:
     application/json`; body exactly `{"model": <id>, "input": <prompt>}`.
     The image is the last element with `"type": "image"` and a string
     `data` among the `content` arrays of `steps[]` whose `type` is
     `"model_output"`. None is `.noImage`; a body that does not decode is
     `.malformed`. The key is never in the URL.
   - **OpenAI:** `POST <openAIBaseURL>/v1/images/generations`; header
     `Authorization: Bearer <key>`; body exactly `{"model": <id>,
     "prompt": <prompt>, "n": 1, "size": "1024x1024"}` (ruby_llm's
     default size). The image is `data[0].b64_json`. An entry with only
     `url` is `.malformed`: the client never fetches a provider's URL.
   - Base64 that does not decode, or decodes to nothing, is `.malformed`.
     More than `maxImageBytes` is `.tooLarge`.
   - Verify: `ImageGeneratorTests` (below), no Mongo needed.

4. **Suggest.** `SystemPrompts.imagePrompt(_:)`, word for word from
   `system_prompts.rb:120-137`, ending in one newline like the others.
   `MessagesRequest.encode` omits an empty `system`.
   `ImagePromptSuggester.suggest(for:settings:anthropic:on:)` builds
   `MessagesRequest(model: settings.chatModel, maxTokens:
   settings.maxTokens, system: "", messages: [Turn(role: .user, content:
   SystemPrompts.imagePrompt(context))])` with `PostContext.text(for:
   post, titleOverride: nil, subtitleOverride: nil, on:)`, calls
   `stream`, joins the text and trims whitespace and newlines.

5. **Job.** `struct GenerateFeaturedImageJob: Job, Equatable { var postID,
   prompt, userID }`, `maxAttempts` 1. `perform`:
   1. Load the post by id; gone means log and return.
   2. `SiteSetting.current`, `imageGenerationModel`, its provider, the key
      from `application.imageGeneration.apiKey(provider)`. No key is
      `.missingKey(<variable name>)`.
   3. Generate.
   4. `application.cumulus.attachments.store(data, filename:
      "ai-featured-\(postID.hexString)-\(Int(job.now.timeIntervalSince1970)).png",
      accepting: .images)`. `AttachmentRefused` becomes
      `.notAnImage(refused.description)`. A stored GIF is purged and
      becomes `.notAnImage`.
   5. Create the candidate; if that throws, purge the file and rethrow.
   6. Delete and purge the post's other candidates.
   7. Broadcast `.replace("ai-image-modal-content",
      AdminAiImagePreview(candidate:))` to `.postAiImage(postID)`.
   - Any `ImageGenerationError`: log one warning with the post id and the
     redacted debug description, broadcast `.replace(…,
     AdminAiImageError(message: error.userMessage))`, then throw it.
   - `CancellationError`, or a cancelled task: rethrow, broadcast nothing.
   - The post is never written. Register the job; move the job-list pin.

6. **Routes, guard, controller.**
   - `Routes.adminPostAiFeaturedImage = NestedResource("ai/featured_image",
     under: adminPosts, create: …create, destroy: …destroy)`;
     `Routes.suggestAdminPostAiFeaturedImagePrompt = Member(of: adminPosts,
     post: "ai/featured_image/suggest_prompt", …suggestPrompt)`;
     `Routes.saveAdminPostAiFeaturedImage = Member(of: adminPosts, post:
     "ai/featured_image/save", …save)`.
   - In `Routes.body`, inside `Group(before: RequireAuthentication(),
     LoadAdminLayout())` and after the `RequireAIConfigured` group, add
     `Group(before: RequireImageAIConfigured()) { adminPostAiFeaturedImage;
     suggestAdminPostAiFeaturedImagePrompt }` and, beside that group,
     `saveAdminPostAiFeaturedImage`. Save calls no provider, so a
     candidate made before a key was removed can still be saved. Cancel
     shares the `NestedResource` with Generate, so it is behind the guard
     too; that is harmless, since with the keys off there is no modal and
     the next generation or the post's delete discards the candidate.
     None of them is inside the `RequireAIConfigured` group: one filter
     names every missing variable.
   - `RequireImageAIConfigured` reads `req.application.integrationKeys`
     and `Current.site.value.imageProvider` (`LoadAdminSite` set it). It
     collects `ANTHROPIC_API_KEY` when that is unset and
     `IntegrationKeys.imageVariable(provider)` when that is unset; if the
     list is not empty it sets `req.flash.alert` to `"Set <A> in the
     environment to enable image generation."` or `"Set <A> and <B> in
     the environment to enable image generation."` and throws
     `Abort.redirect(to: Routes.adminSettings.editPath())`. Prose's
     sentence is not copied. The form token check runs before any filter,
     so a POST without a token is 422 first.
   - Every action starts with `Post.editable(by:
     Current.user.value).find(\.slug, slug, on: req.db)`.
   - `suggestPrompt`: `.stream(.replace("ai-image-modal-content",
     AdminAiImagePromptForm(suggestion:)), orRedirect: editor)`. An
     `AnthropicError` answers `.stream(.replace(…,
     AdminAiImageError(message: error.userMessage)), orRedirect: editor)`
     after one warning with its redacted description. A missing Claude
     key at call time is the same error box.
   - `create`: `prompt` trimmed; blank throws
     `Abort(.unprocessableEntity)` before anything is enqueued; otherwise
     enqueue and answer `.stream(.replace(…, AdminAiImageLoading()),
     orRedirect: editor)`.
   - `save`: parse `candidate` as an `ObjectID`; find it for this post;
     `delete(on:)` it. If any of the three fails, answer the error box
     "That image is no longer available. Generate a new one." Then do
     what `set_featured_image` does
     (`app/services/mcp/McpTool+Assets.swift:108-126`): remember
     `post.status` and `post.featuredImage`, set `post.featuredImage =
     candidate.image`, `try await post.save(attachingImage: true, on:)`,
     purge the replaced image, `post.emitWebhooks(from: previous,
     autosave: false, …)`. If the save throws, purge the candidate's file
     first; a `ValidationFailed<Post>` then answers the error box with
     its full messages, anything else is rethrown. Success answers
     `.stream(.replace(…, AdminAiImageSaved()), orRedirect: editor)`.
   - `destroy` (Cancel): `FeaturedImageCandidate.discardAll(for: post.id,
     …)`, answer `.stream(.replace(…, AdminAiImageSuggesting()),
     orRedirect: editor)`.

7. **Views and script.**
   - Port the five Rails partials' markup and texts. Each root element
     has `id="ai-image-modal-content"`, because `replace` replaces the
     element itself.
   - No component rendered by the job may read `Current.*` or
     `context.csrfTokenField`: a job has no request, and an unset
     `RequestLocal` traps. So no button in the preview or the error box
     is a form. Each is `type="button"` with a `data-action`, and the
     script sends the token in `X-CSRF-Token` through `lib/request`.
     "Try Again" is `click->ai-image-modal#regenerate`.
   - The preview's Save button carries the candidate id
     (`data-ai-image-modal-candidate-param`); the image is `<img src={
     candidate.image.url }>`.
   - `post_settings_fields.html`: the featured-image `<div>` gets
     `data-controller="ai-image-modal"`,
     `data-ai-image-modal-url-value={ aiImage.path }` and
     `data-autosave-rebase="data-ai-image-modal-url-value"` only inside
     `@if let aiImage`; so do the "or" line, the button and `<AdminAiImageModal>`.
     With `aiImage` nil the markup is byte-identical to today's, which
     keeps `AdminPostsViewTests`' whole-page pins.
   - The script has one URL value (the autosave rebase rewrites one
     attribute per element after a slug change) and derives
     `…/suggest_prompt` and `…/save` from it. `generate` posts `new
     URLSearchParams({ prompt })`, not `FormData`: the route takes no
     multipart and would answer 415. `save` posts `candidate`. `cancel`
     closes, then sends `DELETE` to the URL. `savedTargetConnected()`
     closes and calls `Turbo.visit(window.location.href)`.
   - `renderEdit` sets `aiImage` when `keys.anthropic &&
     keys.image(Current.site.value.imageProvider)`, with `path:
     Routes.adminPostAiFeaturedImage.path(savedSlug)`. The AI panel's
     subscription is signed by the helper of D9, here and in
     `AiConversationsController.create`.

8. **Environment and docs.** `compose.yaml`, `.env.example`, `README.md`,
   the `ProductionSettingsTests` pin, the doc comments.

9. **Gates.** `swift format lint`, then through the gate script:
   `bin/check` (macOS), `bin/linux-check` (`swift:6.4-noble`),
   `bin/demo-m1`. State each result in the PR body.

10. **Owner's manual check, recorded in the PR.** With
    `ANTHROPIC_API_KEY`, `GEMINI_API_KEY` and `OPENAI_API_KEY` set, run
    the app with a worker. On a post's edit page: Settings tab, "Generate
    with AI", wait for the prompt, Generate, and see the preview appear
    without a reload. Click Cancel, reload, and confirm the featured image
    did not change. Generate again, Save, and confirm it did. In
    Settings, pick an OpenAI model and repeat. Record for each provider:
    the model id, the seconds from Generate to preview, and the stored
    type. If either provider answers in a shape the client rejects, that
    is a bug in step 3; replace the transcribed fixture with the real
    response (image swapped for a small one, key removed).

11. **Cumulus PR.** Tick `docs/issues/m5/README.md:528`; `Closes #467`.

## Test Strategy

Swift Testing. Request and job tests run against a real MongoDB in their
own database and skip cleanly when it is absent
(`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }`, `.serialized`, `.testDatabases`, as
`AiChatTests` declares). Providers are a local stub. **No test calls
Anthropic, Google or OpenAI.**

**Stub.** `AnthropicStub` (`Tests/AppTests/Support/AnthropicStub.swift`)
records every POST on any path and answers scripted bodies, so one
instance serves all three providers: `app.anthropic.baseURL`,
`imageGeneration.geminiBaseURL` and `openAIBaseURL` all point at
`stub.url`, and each test calls one provider. It is not renamed or
edited; a `Script.json(_:status:)` helper goes in the new support file as
an extension. `AiImagesTestDatabase.withApp(keys:site:)` copies
`AiChatTestDatabase.withApp`: `configureTestServices`, then
`configureIntegrationKeys` with the test's own variables, the stub URLs
and keys, `configureTemporaryRoot(variants: ImageVariant.self)`, the
in-process `db prepare`, the site, `queue.reset()`.

**Fixtures** are transcribed from the providers' documentation, not
recorded (no key was available); the README in the fixture directory says
so. Each holds an `{{IMAGE}}` placeholder the test fills with base64 of
`TestImages.png` (or `.jpeg`, `.webp`, `.gif`, `.svg`, `.text`).

`ImageGeneratorTests` (no Mongo; criterion 5 as amended by O1):

- `geminiPostsTheInteraction`: path `/v1beta/interactions`, no query
  string, `x-goog-api-key` equals the key, body keys exactly `model` and
  `input`; the returned bytes equal the PNG.
- `geminiTakesTheLastImageBlock`; `geminiWithoutAnImageIsAnError`.
- `openAIPostsTheGeneration`: path `/v1/images/generations`,
  `Authorization: Bearer <key>`, body exactly `model`, `prompt`, `n: 1`,
  `size: "1024x1024"`; bytes equal the PNG.
- `openAIURLOnlyIsMalformed`: one request received, so nothing was
  fetched.
- `malformedBodies`, parameterized over both providers: not JSON, wrong
  shape, base64 that does not decode, empty image.
- `providerErrorsCarryTheProvidersMessage`, parameterized: 400, 401, 429,
  500 with each provider's error body.
- `theKeyIsNeverInAnError`: a 401 whose body echoes the key;
  `description`, `debugDescription`, `String(reflecting:)` and `dump` hold
  `[redacted]` and not the key.
- `aKeyWithAControlCharacterSendsNothing`.
- `tooLargeIsRefused`: `maxImageBytes` set below the fixture's size, and
  `maxResponseBytes` set below the body's size.
- `aDroppedConnectionIsATransportError` (`.drop`);
  `aStalledAnswerTimesOut` (`readTimeout` set to 200 ms against `.stall`).
- `everyErrorIsUnretryable`: `ImageGenerationError.noImage is any
  UnretryableError`.

`AiImagesTests` (models and settings):

- `declarations`: the candidate's index, round trip, and
  `StreamName.postAiImage(id) == StreamName("post_<hex>_ai_image")`.
- `imageModelResolution`, parameterized: each offered id is itself; each
  retired id is its provider's first offered model; blank and
  `"midjourney"` are the default. Retired ids pass validation.
- `deletingAPostDiscardsItsCandidate`: document and file both gone.
- `imagePromptIsProsesText`: the exact string, in `AiSystemPromptsTests`'
  style.

`AiImagesRequestTests`:

- Criterion 1, `writerCannotUseAnothersPost`: a writer, with a valid
  token, gets 404 from suggest, generate, save and cancel on another
  writer's post; `enqueued(GenerateFeaturedImageJob.self)` is empty, the
  stub received nothing, the post and the other writer's candidate are
  unchanged. Paired with `writerGeneratesOnOwnPost` (200 and one job), so
  the 404 is not the token's 422, and `adminGeneratesOnAnyPost`.
- Criterion 2, `formTokenApplies`: each write is 422 without the token.
  `missingKeysRedirect`, parameterized over (no Anthropic; Gemini model
  without `GEMINI_API_KEY`; OpenAI model without `OPENAI_API_KEY`; none):
  suggest and generate redirect to `/admin/settings/edit`, and the page
  then shows the alert naming exactly the missing variables. Nothing is
  enqueued.
- Criterion 3, `suggestAnswersThePromptForm`: the stub received one
  request whose keys are `model`, `max_tokens`, `messages`, `stream` (no
  `system`), whose single user turn is
  `SystemPrompts.imagePrompt(<context>)`; the answer is one `replace` of
  `ai-image-modal-content` whose textarea holds the trimmed text (use a
  fixture answer with surrounding whitespace). `suggestEscapesMarkup`
  (`markup.sse`): the textarea holds `&lt;`.
  `suggestProviderErrorIsEscaped`: a 400 whose message holds `<script>`
  answers the error box with it escaped. `suggestRedirectsWithoutTurbo`.
- Criterion 4, `blankPromptIsRefused`, parameterized (`nil`, `""`, `"  "`):
  422, no job. `generateEnqueuesAndShowsTheLoader`: one job with the
  trimmed prompt, the post's id and the user's id; the answer is the
  loader.
- Criterion 7 (Save, Cancel): `saveMakesTheCandidateTheFeaturedImage`
  (the post's `featuredImage` is the candidate's image, the candidate
  document is gone, the replaced image's file is gone, the answer holds
  the `saved` target); `saveOfAnotherPostsCandidateIsRefused` (the id of
  a candidate on the user's *other* post: error box, both posts
  unchanged); `saveTwiceAttachesOnce`; `saveOfAGarbageIDIsRefused`;
  `cancelDiscardsTheCandidate` (document and file gone, post unchanged).
- Criterion 9, `editPageSubscribesOnlyWithTheKeys`: with all keys the
  page has the button and exactly one `<turbo-stream-source
  src="/admin/streams?s=`, whose signed names are the chat's and the
  post's image stream; with the provider key off there is no button and
  the one source names only the chat, as before #467. "New AI
  conversation" answers a source with the new chat's name and the image
  stream (`newConversationKeepsTheImageStream`), or the chat's alone with
  the provider key off. The new-post page
  never has the button. `streamRefusesAnonymous`: a GET of that `src`
  with no session cookie is redirected to sign-in. Do **not** GET it
  signed in: the in-memory tester collects the body and the request never
  returns (ADR 0071 decision 10).
- `scripts`: the importmap pins `controllers/ai_image_modal_controller`;
  the script's source contains `/suggest_prompt` and `/save`, posts
  `prompt` and `candidate`, and those equal the routes' paths and the
  controller's field names (as `AiChatRequestTests.scripts` does).

`GenerateFeaturedImageJobTests` (each records
`app.cumulus.streams.record(.postAiImage(post.id))` and drains with
`performEnqueued()`):

- Criterion 7, `broadcastsThePreviewAndLeavesThePost`, parameterized over
  a Gemini and an OpenAI model: one `replace` of
  `ai-image-modal-content` holding the candidate's image URL and id; one
  candidate for the post; `Post.find` equals the post from before.
- `aSecondGenerationReplacesTheFirstCandidate`: one candidate left, the
  first file gone.
- Criterion 6, `notAnImageFails`, parameterized over SVG, text and GIF
  bytes, and `tooLargeFails`: the error box, no candidate, no file under
  the storage root's public directory, `performEnqueued` throws
  `ImageGenerationError`.
- Criterion 8, `providerErrorShowsTheEscapedBoxAndIsNotRetried`,
  parameterized over 400, 429 and 500: the recording is one `replace`
  with the provider's message escaped (use a message holding `<b>`); the
  drain throws the error; a second `performEnqueued(at: Date() + 86_400)`
  sends nothing more (the stub still has one request).
- `aRetiredModelUsesItsProvidersCurrentOne`: a site storing `gpt-image-1`
  sends the first OpenAI id.
- `aKeyRemovedMeanwhileShowsTheErrorBox`.
- `aDeletedPostBroadcastsNothing`.

**Existing tests that change, and why none is a regression:** the eight
pins listed under "Files to Touch" record lists (routes, jobs, models,
importmap keys, compose variables, a default) that this issue lengthens
or changes by design. `AdminPostsViewTests`' whole-page pins must **not**
change: if they do, the keys-off markup moved, which is a bug.

**Not covered by a test, and why:** the Stimulus controller's behaviour
(prose-swift has no JS harness) and the live wire formats. Step 10 covers
both.

## Non-Goals

- Do not offer or call any shut-down model id, and do not implement
  `:predict` or the `dall-e-3` URL download.
- Do not fetch any URL a provider returns.
- No image edits, masks or variants of the candidate; no `aspect_ratio`,
  `response_format`, `quality` or `size` setting beyond the fixed
  `1024x1024` for OpenAI. A follow-up can add landscape output.
- No storing or editing of keys in settings; no env variable for the
  model.
- No recurring job to sweep candidates (D1), so no edit to
  `app.cumulus.queue.recurring`.
- Do not add a non-streaming Anthropic call, rename `AnthropicStub`, or
  change the shared client's timeout line in `configure.swift`.
- Do not refactor `McpTool+Assets.swift` to share the "set featured
  image" sequence with `save`. Suggested follow-up issue: one
  `Post.replaceFeaturedImage(with:…)` used by the MCP tool, the REST API
  and this controller.
- Do not put the routes under `RequireAdmin`, and do not add a second
  `Broadcasts` route to bind the stream to admins (D3).
- Do not add the candidate to `Post`, to exports, to the REST API or to
  MCP.
- No prompt length cap beyond the route's 1 MiB body limit; the provider
  refuses what it will not take and the error box shows why.
- No dependency is added. AsyncHTTPClient is already declared.
- No cumulus source file changes.

## Risks

- **The Gemini client is written from documentation.** The Interactions
  response shape (`steps[].content[]`, `type: "image"`, `data`) and the
  `Api-Revision` value were read on 2026-12-18 and never exercised. Step
  10 is the first real call. The decode is kept narrow so a different
  shape fails as `.malformed` or `.noImage`, visibly.
- **Provider ids keep moving.** `gpt-image-2` is already scheduled for
  2027-02-10. The retired-id rule means a shut-down id needs only a list
  edit.
- **Generation time.** A slow image can pass 180 s; the user then sees
  the transport error box and may be billed. The value is one setting.
- **The modal has no automated test.** A typo in a target name ships
  green. Step 10 is the guard; the `scripts` test catches path and field
  drift only.
- **Lost preview.** A reload during generation loses the broadcast; the
  candidate waits for the next generation or Cancel. Same in Prose.
- **Two overlapping generations for one post** can each delete the
  other's candidate (step 5.6), leaving no candidate while both modals
  show a preview. Save then answers "no longer available". Accepted: it
  needs two jobs finishing within milliseconds.
- **Failed jobs are kept** (D5) with the prompt in their payload. That is
  ADR 0040's rule for an `UnretryableError`; it is new for this app's AI
  jobs (`AiResponseJob` returns normally).
- **Shared files.** `routes.swift` and `AdminPostsTests` (PR 83, #459),
  `configure.swift`, `SeedsTests`, `bin/demo-m1`,
  `PublishScheduledPostsJobTests`, `AppTests`, `compose.yaml`,
  `.env.example`, `README.md` (#603, #605, #608, #614). Every edit is an
  append to a list; expect a rebase and re-read each pin after it.
- **`Member(of: adminPosts, …)`** has no caller yet on a `Resources` with
  `acceptingUploads`; it should compile (`acceptingUploads` returns
  `Self`). If it does not, that is a framework gap: stop.
- **A developer's exported keys.** `configureTestServices` forces all
  three keys off, so other suites do not grow a modal; the new suite opts
  in. Check that no other helper calls `configureIntegrationKeys` with
  the real environment.

## Complexity Assessment

high — agreed with the label: two provider clients (one against an API
Prose's source never used), a new model with a claim-by-delete lifecycle,
a job that broadcasts, a modal script with no test harness, about ten
shared pin files, and an owner decision on dead model ids before any code.

## Amendment 2: review fixes (2026-12-21, owner approved all seven)

From the review of prose-swift#87 (`11bea84`). Where this section and the
text above disagree, this section wins. R1 to R7 are the owner's numbering.

- **R1 and R5. Save updates in place and never reloads.** Save answers one
  stream response with two actions: replace `#featured-image-preview` with
  the new image, and replace `ai-image-modal-content` with a "saved"
  content whose target makes the script close the modal once. The
  `Turbo.visit` goes away, and with it the reload loop and the loss of
  unsaved text. When `aiImage` is set, `#featured-image-preview` is always
  in the page, empty without an image, so there is something to replace.
  The keys-off markup stays byte-identical. The `saved` target must not
  fire again when Turbo restores or previews a cached page. This differs
  from Prose, which reloads. A non-Turbo Save still redirects to the
  editor.
- **R2. Only a Turbo Stream answer is rendered.** `generate` returns early
  on a blank prompt. For any other answer that is not
  `text/vnd.turbo-stream.html` (404, 422, 500, a followed redirect), the
  modal shows its error box instead of handing the body to Turbo. The
  server's 422 for a blank prompt stays (criterion 4).
- **R3. A late image cannot take over the modal.** Each Generate has its
  own id, carried by the job and by the loader's element. The job's
  broadcast targets that element, so once the modal has moved on it
  matches nothing. `ai-image-modal-content` stays the id of the modal's
  content for every other answer, and the job's answer puts it back. The
  image of a cancelled generation is not kept as a candidate either.
- **R4. A post deleted during generation leaves nothing.** After creating
  the candidate the job checks the post again, and deletes the candidate
  and purges its file if the post is gone.
- **R6. Typing in the prompt does not autosave the post.** The modal keeps
  its `input` and `change` events from reaching the settings tab's
  autosave action.
- **R7. A network failure shows the error box** with Try Again, for every
  request the modal makes, and leaves no unhandled rejection.
- **Two notes from the review:** the Cancel tests send a real `DELETE`,
  as the script does; a provider message is capped before it reaches the
  error box or the stored job error.
- **Not changed:** a Save refused by validation still discards the
  candidate, and closing the drawer with the modal open still leaves the
  page's scroll locked, as in Prose.

`lib/request.js` is shared by other controllers. R2 and R7 belong in the
modal's script, or in a new helper beside it; the behaviour of the
existing helpers does not change.

Order: merge `origin/master` (it has #459) first, then the fixes, each
server-side one with a test that fails before it. The script fixes are
proved in a real browser against the running app with stub providers,
because prose-swift has no JS harness.
