---
title: "Core/View: Turbo Stream responses, Accept negotiation and the stream outcome (per the ADR from draft 01)"
labels: [complexity:high, area:core, area:view, kind:feature]
depends_on: [01-design-turbo-streams]
---
## Milestone & why now
M4. This implements the ADR from draft 01. Comments (draft 11), loves
(draft 12) and the subscribe form (draft 10) answer Turbo Streams, and
the M4 acceptance line ("without full page loads") depends on it.

## App-developer API
As accepted in draft 01's ADR. The shape below is illustrative only:
```swift
return .stream({ $0.replace("love_button_\(post.id.hexString)", with: LoveButton(post: post, loved: true)) },
               orRedirect: Routes.posts.path(post.slug))
```

## Rails analogue / deliberate divergence
`respond_to … format.turbo_stream` and turbo-rails' tag builder. See
draft 01's ADR.

## Acceptance Criteria
- [ ] `TurboStream` renders each action as
      `<turbo-stream action="…" target="…"><template>…</template></turbo-stream>`.
      The target is attribute-escaped, and `remove` has no template.
      Test `streamActionsRender`, plus a test that a target containing
      `"` is escaped.
- [ ] A request with `Accept: text/vnd.turbo-stream.html` gets the
      stream answer with `Content-Type: text/vnd.turbo-stream.html;
      charset=utf-8`. A request without it gets the HTML fallback
      (303 or page). Test `negotiatesStreamByAccept`.
- [ ] The invalid stream answer is 422 and the valid one is 200. Test
      `streamStatusCodes`.
- [ ] A write action still cannot return a plain 200 page. Add a
      compile-fail test, extending ADR 0027's probe.
- [ ] Streamed templates render with the request's `RenderContext`:
      a streamed form contains the request's form-token field. Test
      `streamedFormCarriesToken`.
- [ ] Flash behaviour on a stream answer matches the ADR, and is tested.
- [ ] `TestBrowser` can send a stream request and expose the parsed
      actions (action, target, HTML) to the test. It is used by the
      tests above and documented for app tests.
- [ ] The fixture app has one stream-answering action, exercised
      end-to-end.
- [ ] The vendored `turbo.min.js` version is recorded in
      `vendor/README.md`, and it handles stream responses to `fetch`
      form submits. Verify this by hand in the fixture app or
      prose-swift, and record it in the PR.
- [ ] If draft 01's ADR keeps a JSON outcome, it is implemented and
      tested here.

## Tests
Unit (rendering), integration through `TestBrowser` (negotiation,
status, token), and compile-fail.

## Out of scope
- WebSocket broadcasts (M5 proposal).
- Generator output: `cumulus g scaffold` does not emit stream actions.
