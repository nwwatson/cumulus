---
title: "Port: AI featured images — suggest a prompt, generate with Imagen or gpt-image, broadcast on `post_<id>_ai_image`"
labels: [complexity:high, area:port, kind:feature]
depends_on: [39-port-ai-chat, 23-port-featured-image-upload-and-variants]
---
## Milestone & why now
M5, track E, kept (owner decision 1, 2026-12-15). prose-swift has no
image generation; its featured image is a `featuredImagePath` string
(`app/models/Post.swift:29`) with no upload path until draft 23.

Prose's behaviour:
- **Routes** (`config/routes.rb:101-103`): `POST
  /admin/posts/:slug/ai/featured_image` and `…/suggest_prompt`.
- **Guard** (`concerns/ai/configurable.rb:17-24`): both need the Claude
  key **and** the key of the image model's provider, else a redirect to
  settings naming the provider. The port reads the keys from the
  environment, not settings (owner decision 5, 2026-12-15):
  `ANTHROPIC_API_KEY`, plus `GEMINI_API_KEY` for an Imagen model or
  `OPENAI_API_KEY` for an OpenAI model. All are optional; the app boots
  without them and image generation is off.
- **Suggest** (`admin/ai/featured_images_controller.rb:6-30`,
  `ai/image_prompt_suggester.rb`): one non-streaming chat call with
  `SystemPrompts.image_prompt(context)` (`system_prompts.rb:120-137`); the
  stream answer replaces `ai-image-modal-content` with the prompt form,
  or with an error partial. It is synchronous, in the request.
- **Generate** (`:32-47`): a blank prompt is 422; otherwise
  `GenerateFeaturedImageJob` is enqueued and the modal shows a loader.
- **The job** (`generate_featured_image_job.rb`): `RubyLLM.paint(prompt,
  model:)`, attaches the PNG as the post's featured image **at once**
  (`:10-14`), then broadcasts a replace of `ai-image-modal-content` on
  `post_<id>_ai_image` with the preview (Save / Regenerate / Cancel), or
  the error partial. The modal subscribes with `turbo_stream_from`
  (`_featured_image_modal.html.erb:1`).
- **Save and Cancel** (`ai_image_modal_controller.js:24-41`): Save reloads
  the editor; Cancel only closes the modal. The image is already attached
  either way, so Cancel does not undo it (a Prose defect, below).
- **Models** (`site_setting/ai_configuration.rb:10-17`): three Imagen 4
  ids routed to Gemini, `gpt-image-1`, `gpt-image-1-mini` and `dall-e-3`
  routed to OpenAI; default `imagen-4.0-generate-001`.
- **Wire formats**, verified in the installed ruby_llm 1.16.0
  (`providers/gemini/images.rb`, `providers/openai/images.rb`):
  - Gemini: `POST models/<id>:predict` with `{instances:[{prompt}],
    parameters:{sampleCount:1}}`; the image is
    `predictions[0].bytesBase64Encoded`, with `mimeType`.
  - OpenAI: `POST images/generations` with `{model, prompt, n:1, size}`;
    the image is `data[0].b64_json` or, for `dall-e-3` by default,
    `data[0].url`, which ruby_llm then downloads.

**Prose defect:** Cancel leaves a generated image as the featured image.
The port fixes it (owner decision 2, 2026-12-15): the job stores the
image as a candidate, and only Save makes it the featured image.

## App-developer API
App code. Broadcast spelling per draft 03, attachments per drafts 10/23:
```swift
struct GenerateFeaturedImageJob: Job {
    var postID: ObjectID; var prompt: String; var userID: ObjectID
    func perform(_ job: JobContext) async throws {
        let image = try await ImageGenerator(model: settings.imageModel).generate(prompt: prompt)   // key from GEMINI_API_KEY or OPENAI_API_KEY
        let candidate = try await job.storage.store(image.data, contentType: image.mimeType)
        try await job.broadcast(to: "post_\(postID.hexString)_ai_image",
            .replace("ai-image-modal-content", FeaturedImagePreview(postID: postID, candidate: candidate)))
    }
}
```

## Rails analogue / deliberate divergence
`RubyLLM.paint` becomes two small HTTP clients written against the
formats above. Model ids come from configuration, as in draft 39. Ask
for base64 from `dall-e-3` (`response_format: b64_json`) so the job never
fetches a provider-supplied URL. The candidate-then-save flow is the
decision 2 fix.

## Acceptance Criteria
- [ ] Both routes are admin-only and check the form token. With
      `ANTHROPIC_API_KEY` unset, or the selected provider's variable
      (`GEMINI_API_KEY` or `OPENAI_API_KEY`) unset, they redirect to
      settings with an alert naming the missing variables. Prose's text,
      "Add your Anthropic and … API keys in Settings"
      (`configurable.rb:22`), no longer fits and is not copied. Tests.
- [ ] Suggest calls the chat model (draft 39's client, non-streaming)
      with Prose's `image_prompt` text and answers a stream replacing
      `ai-image-modal-content` with the prompt form holding the trimmed
      suggestion; a provider error renders the escaped error partial.
      Test against a stub server.
- [ ] Generate with a blank prompt answers 422 and enqueues nothing;
      otherwise it enqueues the job and answers the loader. Test.
- [ ] The Gemini client posts Prose's `:predict` body with the key in a
      header, never in the URL, and decodes `bytesBase64Encoded`. The
      OpenAI client posts `{model, prompt, n: 1, size}` (plus
      `response_format: b64_json` for `dall-e-3`) and decodes `b64_json`.
      Unit tests with recorded responses; a malformed body is an error.
- [ ] The decoded bytes must sniff as PNG, JPEG or WebP and stay under
      draft 10's size cap, or the job fails with the error partial. Test.
- [ ] The job broadcasts the preview on `post_<id>_ai_image` and does
      not change the post. Save sets the candidate as the featured image
      through draft 23's path; Cancel discards it. Tests (owner decision
      2: fix).
- [ ] A provider error broadcasts the escaped error partial, and the
      job does not retry a 4xx (`UnretryableError`, ADR 0040 §5). Test.
- [ ] The modal page subscribes to `post_<id>_ai_image` only for an
      admin session (draft 13's authorisation). Test.
- [ ] Manual check, recorded in the PR: one image from each provider
      appears in the modal without a reload.

## Tests
prose-swift `AppTests` against a real Mongo; providers are local stub
servers. No test calls Google or OpenAI.

## Out of scope
- Image edits and masks (ruby_llm supports them; Prose never calls them).
- Variants of the generated image (draft 23 makes them like any upload).
- Storing or editing the Gemini and OpenAI keys in settings: they are
  environment variables (owner decision 5).
