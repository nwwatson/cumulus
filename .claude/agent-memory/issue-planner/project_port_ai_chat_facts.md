---
name: port-ai-chat-facts
description: Facts found planning #466 (AI chat port) that outlast it - TurboStream has no remove (ADR 0063 pre-authorises it), broadcast components cannot read Current, JobContext init is package, StreamSubscription cannot be built in a view test, where to verify Anthropic model ids and API version, retired setting values and whole-document saves
metadata:
  type: project
---

Found 2026-12-17 planning #466 (cumulus 1e478ea, prose-swift ace1337). Nothing was built; re-check before citing.

- **`TurboStream` has only `append`, `append(_:text:)` and `replace`.** ADR 0063 decision 1 says `remove`, `prepend`, `update`, `before`, `after` are "added when a port pulls one" (no new ADR). Prose's two `remove`s are the AI message answer and `subscriber_labelings`. A port that needs one is a small framework gap: flag it, do not plan a replace-with-nothing workaround.
- **A component broadcast from a job must not read `Current.*`:** there is no `RequestScope`, and an unset `RequestLocal` traps the test process. Pass everything as props.
- **`JobContext.init` and the queue worker are `package`,** and `performEnqueued` runs without a worker: a job cancelled on its last attempt is parked as failed, never released. An app test cannot reproduce a shutdown release; test "same payload run again is safe" instead and leave the release to CumulusQueueTests plus a manual step.
- **`StreamSubscription` has a `package` init,** so a view test cannot build a page that takes one; test such pages through a request. #458's idiom: match `<turbo-stream-source src="/admin/streams?s=`.
- **Editor facts:** `editor_drawer_controller.js` dispatches `tab-shown` on its panel target, so a listener inside the panel needs `@window`; the layout hard-codes `data-editor-drawer-active-tab-value="settings"` (Prose: `ai` when available); `data-autosave-rebase="<attr>"` rewrites any attribute holding the post URL after a slug change; the drawer sits outside `#post_form`, so a `<form>` in it is not nested.
- **Anthropic facts are checkable without a key:** `platform.claude.com/docs/en/about-claude/models/overview.md`, `/api/versioning.md`, `/api/migration-2026-10-21.md`, `/build-with-claude/streaming.md` are plain markdown over curl. On 2026-12-17: ids `claude-opus-5-5`, `claude-sonnet-5-5`, `claude-haiku-5-5`, `claude-fable-5-2`; version `2026-10-21` rejects sampling parameters; `x-api-key` still accepted; Opus 5.5 always thinks and thinking counts against `max_tokens`.
- **Retiring an allowed value of a `SiteSetting` field breaks unrelated saves:** the inclusion rule runs on every whole-document save (newsletter settings, ActivityPub key pair). Keep retired values valid to store and fall back at use.
- **prose-swift already declares `AsyncHTTPClient`** (#469 added it); `app.http.client.configuration.timeout` was not set as of ace1337.
- **A developer's exported key changes what other suites render** once a page branches on it; #458's `configureTestServices` (`Tests/AppTests/Support/TestServices.swift`) is the place to force integrations off.
- **Open prose-swift PRs can own files a later port needs** (#60 owned `admin_streams_routes.swift` and `StreamName+Prose.swift`): check `gh pr list --repo nwwatson/prose-swift` and plan byte-identical lines.
- Rails `PostContextBuilder` is not Action Text's `to_plain_text`: its own block list, `truncate(50_000)` is 49,997 + `...`, and an empty-string override is truthy in Ruby.

**Why:** each changed scope or a test design in the #466 plan and none is in an ADR.

**How to apply:** #467 (AI images), #470 (exports broadcast), #458 follow-ups and any port that broadcasts from a job or streams from a provider. Related: [[cumulus-port-outbound-http-facts]], [[cumulus-streaming-response-facts]], [[cumulus-port-editor-layout-facts]], [[cumulus-port-admin-twin-facts]], [[cumulus-queue-facts]].
