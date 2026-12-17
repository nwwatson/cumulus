# Issue #487: Core: a write action's Turbo Stream answer cannot carry Cache-Control: no-store

Planned 2026-12-17 against origin/master `1e478ea`.

**Verdict on the ADR gate: shape 1 is sound and adds no app-developer API.
The issue does not need `/design-api`.** The reasoning is under ADR Coverage.

## Understanding

The one response that shows a newly created secret (an API token in #462, a
webhook signing secret in #469) is the 200 Turbo Stream answer of
`FormOutcome.stream` (ADR 0070 decision 11). #462's criterion asks that this
response carry `Cache-Control: no-store`. App code cannot add it:

- `FormOutcome.streamResponse` (`Sources/CumulusCore/FormOutcome.swift:288-299`)
  builds the 200 and sets only `Content-Type`.
- `FormOutcome` has no header parameter; `Resources`/`Member`/`NestedResources`
  write actions must return `FormOutcome`; `BeforeFilter` cannot see a
  response; `PostRoute` needs `formToken: .skip`.

This plan makes every `FormOutcome.stream` 200 answer `Cache-Control: no-store`
(the issue's first shape). No type, method or parameter is added.

**Prose source.** The issue names no Prose file itself; it points at #462,
which names `prose-rails/app/controllers/admin/api_tokens_controller.rb`. I
read it (prose-rails `c176ff7`). Prose's `create` puts the raw token in
`flash[:raw_token]` and redirects; the token is then shown by the index GET.
Nothing in `prose-rails/app` sets `no-store` (the only `Cache-Control` written
is `max-age=60, public` in `activity_pub/base_controller.rb:15`). So there is
no Rails behaviour to copy: the header is a consequence of the Cumulus-side
divergence (ADR 0070 decision 11, the secret is in a stream answer because the
Cumulus flash cookie is readable). The plan is written against #462's
criterion, not against Prose.

**Two acceptance criteria, two repositories.** Criterion 1 is this cumulus PR.
Criterion 2 (prose-swift's create answer asserts the header) is in
`nwwatson/prose-swift` and is a follow-up; see "Follow-up tracking" under
Order of Operations. The cumulus PR therefore says "Part of #487" and must
**not** say "Closes #487".

## Milestone

M5 (PRD §5, "the long tail"). The Prose need is the admin API tokens page
(#462, `admin/api_tokens_controller.rb`) and outgoing webhooks (#469, the
signing secret shown once; owner's comment on #487, 2026-12-16). #462 closed
with the header waived by the owner on 2026-12-16; this issue carries it.

## ADR Coverage

**No new API surface.** No `/design-api` run and no new ADR number. The change
is a default on an answer ADR 0063 already owns, recorded as a dated in-place
note on ADR 0063 (precedents: `docs/adr/0040-queue.md:488`,
`docs/adr/0064-nested-resource-and-nested-member.md:180`,
`docs/adr/0084-…md:101`, all `*Amended <date> (#N): …*`).

Why the default is correct for every `.stream` 200, checked point by point:

1. **It is per-session by construction.** ADR 0063 decision 4: every streamed
   template renders with the request's `RenderContext`, which carries that
   browser's form token (`streamResponse` passes
   `request.signedCookies[FormToken.cookieName]`). No stream answer is
   reusable for another client, whatever the app streams.
2. **It answers a write.** The body is the result of the write that just ran.
   There is nothing to revalidate and no later request it could serve.
3. **ADR 0063 already assumes it is never stored.** Decision 2: "No
   `Vary: Accept`. These are answers to non-GET requests, which no shared
   cache stores." The answer is negotiated by `Accept` with no `Vary`, so a
   cache that did store it could hand a stream body to a page request.
   `no-store` states the assumption on the wire. It does not contradict any
   sentence in ADR 0063; it is a pointer note, not a superseding record.
4. **The GET case.** `FormOutcome` is `AsyncResponseEncodable`, and `Get`
   accepts any such type (`Sources/CumulusCore/Routing/Get.swift:61,79`), so
   nothing stops a GET action from returning `.stream` (Turbo sends the
   stream `Accept` on a GET form with `data-turbo-stream`). A GET 200 can be
   stored by a cache; there the missing `Vary` is a real fault and `no-store`
   is the fix. The default covers it without further code.
5. **Turbo does not read it.** Read from the vendored Turbo 8.0.23
   (`Sources/cumulus/AppTemplate/vendor/javascript/turbo.min.js`): the only
   "cache-control" Turbo knows is the `turbo-cache-control` meta tag for its
   own page snapshots. It never inspects a fetch response's `Cache-Control`.
   Stream handling (`StreamObserver.inspectFetchResponse`) keys on the
   content type only. The header changes nothing Turbo does.
6. **No other ADR sets a contrary policy.** There is no general
   `Cache-Control` ADR. The existing uses are per-answer literals:
   assets (ADR 0011: `no-cache` / `public, max-age=31536000, immutable`),
   attachments (ADR 0069/0082: the same pair, and `private, no-store` on the
   admin download, `Sources/CumulusCore/Storage/AttachmentStore.swift:237`),
   the SSE broadcast (`no-cache`, ADR 0071, `Streams/Broadcasts.swift:108`).
   None of them touches a `FormOutcome` answer, and none is changed here.
7. **No test or doc says otherwise.** No test under `Tests/` reads
   `Cache-Control` on a `FormOutcome` answer (the four files that mention the
   header are assets, attachments and broadcasts). No test compares a stream
   answer's whole header set. Adding the header breaks nothing existing.
8. **No app needs it absent.** There is no opt-out and none is planned. If a
   port ever needs a different value on a stream answer, that is the issue's
   second shape and goes through `/design-api` then.

The header value is `no-store`, alone: it is what the #462 criterion spells,
and one directive needs no ordering care. (`private` adds nothing once
nothing may be stored.)

## Files to Touch

- `Sources/CumulusCore/FormOutcome.swift` — in `streamResponse(_:for:)`, after
  `response.headers.contentType = .turboStream`, add
  `response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")`.
  Write it as a string literal, the house idiom
  (`AssetMiddleware.swift:45`, `AttachmentStore.swift:237`); do not use
  `HTTPHeaders.CacheControl`. Update three doc comments: the private
  function's (say why: per-session, answers a write, ADR 0063 amended note);
  `stream(_:orRedirect:notice:alert:)`'s first bullet (the 200 also carries
  `Cache-Control: no-store`, so it is safe for a value shown once; the 303
  fallback does not carry it and must not carry the secret); and the type's
  outcome table cell `200 stream` → `200 stream, `no-store``. No signature
  changes.
- `Tests/CumulusCoreTests/TurboStreamOutcomeTests.swift` — pin the header on
  every stream 200 and its absence on the other answers (cases under Test
  Strategy).
- `docs/adr/0063-turbo-stream-responses.md` — one appended italic note at the
  end of decision 2 (after the "No `Vary: Accept`" bullet, before
  `*Rejected:*`), nothing else edited:
  `*Amended 2026-12-17 (#487): the stream answer also carries
  `Cache-Control: no-store`. It renders with one browser's form token and
  answers a write, so no cache may keep it; ADR 0070 decision 11 shows a
  secret in it. The 303, the 422 page and the JSON twin are unchanged. No new
  API.*` (Use the date the PR is written if it differs.)
- `docs/adr/0070-json-responses-bodies-bearer-auth-rate-limit.md` — one
  appended italic note under decision 11's "No framework change." bullet:
  `*Amended 2026-12-17 (#487): the stream answer carries
  `Cache-Control: no-store`, set by `FormOutcome.stream` for every stream
  answer (ADR 0063 decision 2).*` Decision 11's bullet was true of the reveal
  mechanism and false for #462's header criterion; the note closes that gap
  without rewriting the bullet.
- `.claude/skills/cumulus-conventions/SKILL.md` — two short additions: in the
  "Turbo Streams (ADR 0063 …)" bullet (near line 652), one sentence that the
  200 carries `Cache-Control: no-store` and the action cannot set response
  headers itself; in the testing bullet (near line 826), that a test of a
  secret-bearing stream answer checks
  `res.headers[.cacheControl] == ["no-store"]`.
- `docs/issues/m5/README.md` — line 446, the `#487` box: leave it **unticked**
  in this PR and extend the line with the state, e.g.
  `— framework half in <this PR>; prose-swift assertion tracked in
  nwwatson/prose-swift#<n>`. Tick it in the commit that records the
  prose-swift PR (see Follow-up tracking).

Not touched: `Sources/cumulus/AppTemplate/**` (so the
`CUMULUS_GENERATOR_BUILD=1` CLI run is not required), `Sources/CumulusTesting`
(`TestBrowser` and `RenderedTurboStreams` need nothing new; a test reads the
header from the response it already has), `Package.swift`,
`Sources/CumulusCore/Streams/*` (broadcast rendering, a different answer).

## Order of Operations

0. Rebase on `origin/master`. Confirm `streamResponse` is still the only
   place that builds a `.turboStream` `Response`:
   `grep -rn "\.turboStream" Sources` should show `FormOutcome.swift` (the
   assignment) and `TurboStreamNegotiation.swift` (the constant) only.
1. Tests first. Add the assertions in Test Strategy to
   `TurboStreamOutcomeTests.swift`. Run
   `swift test --filter TurboStreamOutcomeTests`: the stream-arm assertions
   fail (`[] == ["no-store"]`), the absence assertions pass. That is the
   mutant check for the new pins.
2. Add the `replaceOrAdd` line and the doc-comment edits in
   `FormOutcome.swift`. The suite passes.
3. Append the two ADR notes (0063 decision 2, 0070 decision 11).
4. Edit `SKILL.md` (two sentences).
5. Edit the M5 ledger line for #487 (not ticked; see above).
6. `swift format` then `bin/check`; state the result in the PR body. PR title
   in the imperative, body says M5 and "Part of #487" (not "Closes").

**Follow-up tracking (criterion 2, not in this PR).** After this PR merges:

- File an issue in `nwwatson/prose-swift` (none exists; `gh issue list -R
  nwwatson/prose-swift --search no-store --state all` returned nothing on
  2026-12-17). Suggested title: "Admin secret reveals assert Cache-Control:
  no-store (cumulus#487)". Body: (a) in
  `Tests/AppTests/AdminApiTokensTests.swift`, test
  `createStreamsTheTokenOnce`, replace the comment at line 157
  ("The Cache-Control: no-store criterion is waived here; it moves to
  cumulus#487.") with
  `#expect(answer.headers[.cacheControl] == ["no-store"])`; (b) the same
  assertion for #469's webhook signing secret in
  `Tests/AppTests/AdminWebhooksTests.swift` (`checkSecretLeaksNowhere`, or the
  two tests that call it at lines 198 and 283), per the owner's comment on
  #487; (c) no app code changes: the header comes from the framework.
- prose-swift depends on cumulus by path (`.package(name: "cumulus", path:
  "../cumulus")`), so the main cumulus checkout must be pulled to a master
  that contains this PR before that test can pass. Pulling it is the owner's
  step; this plan's implementer does not touch that checkout.
- Put the prose-swift issue number on the #487 ledger line (step 5). When the
  prose-swift PR merges, tick the `#487` box, tick both boxes in the issue,
  and close #487.

## Test Strategy

Swift Testing, in the existing suite `@Suite("FormOutcome.stream")`
(`TurboStreamOutcomeTests`), which already drives the real route table
through `app.testing()` with a `TestBrowser`. No Mongo, no goldens, no
generator run. Assert the whole header list,
`response.headers[.cacheControl] == ["no-store"]`, so a second
`Cache-Control` header or a second directive fails too.

- `negotiatesStreamByAccept` (parameterised, 9 rows): in the `streams` arm
  add the `["no-store"]` assertion (4 rows: Turbo's `Accept`, the bare type,
  upper case, `q=0.5`); in the 303 arm add
  `#expect(response.headers[.cacheControl].isEmpty)` (5 rows). This shows the
  header follows the answer that was picked, not the outcome value.
- `streamStatusCodes`: add `["no-store"]` to the success and the
  `kind=failure` stream answers (a failure stream is also a 200 with a form
  and its token); add `.isEmpty` to the `kind=invalid` 422 and the
  `kind=redirect` 303. Rename the test's display string to mention the
  header only if it stays one sentence; otherwise leave it.
- `emptyStreamListAnswersAnEmptyBody`: add `["no-store"]` (the empty 200 is
  the same code path; pin that it has no special case).
- `nestedCreateAnswersAStream`: add `["no-store"]` to the stream answer, so
  the header is proved through `NestedResources` as well as `Resources`
  (criterion 1 says "an app can make a `FormOutcome.stream` 200 answer…": a
  routed action is the app's view of it).

Mutants these kill: deleting the line (every stream arm fails); moving it
into `redirect(to:for:)` or to the top of `encodeResponse` (the `.isEmpty`
rows fail); writing `"private, no-store"` or adding rather than replacing
(the whole-list comparison fails).

The `.isEmpty` assertions pin today's behaviour of answers this issue leaves
alone. That is deliberate: it makes a later change to the 303/422 a visible
decision. No existing test or golden changes meaning; all edits are added
`#expect` lines.

## Non-Goals

- **No header API.** No `headers:` parameter on any `FormOutcome` factory, no
  `.withHeader`, no per-`Group` response headers, no `after`/`around` filter
  (ADR 0010 left those out). That is the issue's second shape and needs
  `/design-api`; nothing in M5 pulls it once the default exists.
- **No opt-out** and no configuration key for the default.
- **`.invalid` 422, the 303s (`.redirect`, `.redirect(toExternal:)`, the
  `.stream` fallback) and the `json:` twin stay as they are.** None is pulled:
  the secret is only ever in the stream answer (ADR 0070 decision 11: the 303
  fallback carries an alert, not the token). A 303 with no freshness
  information and a 422 answering a POST are not stored by caches. If a port
  later shows a secret in a 422 page or a JSON twin, file it then; do not
  widen this PR "for consistency".
- No `Vary: Accept`. With `no-store` it would be redundant, and ADR 0063
  decision 2 declined it.
- No change to SSE broadcasts (`Broadcasts.swift`, `no-cache` by ADR 0071),
  assets or attachments.
- No new CumulusTesting helper for reading the header.
- No prose-swift edit, and no edit, pull or build in the main cumulus
  checkout at `~/Projects/full-stack-vapor/cumulus`.
- No path-matching middleware, in the framework or the app template.
- Do not rewrite ADR 0063 or 0070 prose; append the notes only
  (`docs/adr/README.md`: accepted records are not edited).

## Risks

- **Back/forward cache, not verified.** Chrome reports a not-restored reason
  named `JsNetworkRequestReceivedCacheControlNoStoreResource`. My
  understanding is that it applies only to pages whose own document was
  served `no-store`, but I could not check it here (no browser, no network
  lookup in this session). If it applies more widely, the cost is that a page
  which received a stream answer is reloaded instead of restored when the
  user leaves the site and presses Back. That is a speed cost on one
  navigation, not a correctness fault, and Turbo's own in-app Back uses its
  snapshot cache, which the header does not affect. The PR body should state
  this as unverified. It is not a reason to choose the second shape: a
  secret-bearing answer would want `no-store` under either shape.
- **The header is defence in depth, and the docs must not oversell it.** A
  POST answer with no freshness information is not stored by a conforming
  cache anyway. Doc comments should say "no cache may keep it", not that it
  fixes a known leak.
- **`Part of`, not `Closes`.** If the PR closes #487, criterion 2 loses its
  tracker. The prose-swift issue must exist and be on the ledger line before
  #487 is closed.
- **prose-swift builds against the main cumulus checkout**, which lags master
  until the owner pulls it. Until then prose-swift's stream answers have no
  header and its tests (which do not assert it) keep passing.
- **Line numbers** in this plan are from `1e478ea`; re-find by the quoted
  text.

## Complexity Assessment

low — one line in one private function, added assertions in one existing
suite, and four short doc edits; no new API, type, dependency or migration.

## Amendment (2026-12-17, after review of PR #574)
- A `Get` route may return `.stream` (`Get` takes any `AsyncResponseEncodable`), and it gets the header too. Add one `TurboStreamOutcomeTests` row: a `Get` returning `.stream` answers 200 with `Cache-Control: no-store`.
- Fix the wording that says the stream "answers a write" (the `streamResponse` doc comment, and the ADR 0063 note) so it also covers a `Get` that returns `.stream`.
- Pin the absence on the `json:` twin: one assertion that the JSON answer carries no `Cache-Control`.
- SKILL.md: "an action cannot set response headers itself" becomes "a write action returning `FormOutcome` cannot set response headers itself"; rewrap the long line to match its neighbours.
