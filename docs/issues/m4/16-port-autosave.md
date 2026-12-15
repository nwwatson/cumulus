---
title: "Port: autosave in the post editor (owner's call — M4 or M5)"
labels: [complexity:high, area:port, kind:feature]
depends_on: [06-core-turbo-stream-responses, 09-port-post-versions-and-restore]
---
## Milestone & why now
**This is the owner's call.** The M2 ledger fenced autosave to "M4,
alongside versioning, which shares the drawer". The M3 ledger proposed
M4 again. PRD §5's M4 line does not name autosave, and the acceptance
line does not need it. Version restore works without it (draft 09
creates versions on every save). Drop this draft before filing to move
it to M5. On a yes, keep it last in M4's order.

Prose's behaviour (`autosave_controller.js`, 216 lines;
`concerns/admin/editor_resource.rb:22-34`):
- **Saving:**
  - debounced 3 s; posts FormData with `Accept: application/json`;
  - the first save POSTs, then the controller switches to PATCH and
    calls `history.replaceState(edit_url)`;
  - it follows slug changes;
  - it retries 5 s after an error.
- **Leaving the page:** a `beforeunload` guard, and a back button that
  saves first (10 s timeout). A discard modal appears for an untitled
  new post.
- **Status text:** Unsaved, Saving, Saved, Save failed.
- **Server:** the same create/update actions answer JSON
  `{slug, url, edit_url}` or 422 `{errors}`.
- **Scope:** shared by posts, pages and newsletters. M4 ports posts
  only.
- **Layout:** it lives in the full-screen `admin_editor` layout with a
  top bar.

The framework need is a JSON answer from a write action. That is
question 6 of draft 01's ADR. If that ADR leaves JSON out, this issue
files a `kind:gap` first.

## App-developer API
App code plus whatever outcome draft 01's ADR settles:
```swift
func update(_ req: Request, _ id: ObjectID) async throws -> FormOutcome {
    …
    return .json(EditorSaved(slug: post.slug, url: …, editURL: …), orRedirect: …)
}
```

## Rails analogue / deliberate divergence
`respond_to { |f| f.json { … }; f.html { … } }`. The JS ports verbatim
apart from the `lib/request` import.

## Acceptance Criteria
- [ ] Ownership is decided in the ledger (M4 or M5) before filing.
- [ ] A JSON POST to create answers 201/200 with `slug`, `url` and
      `editURL`. A following PATCH updates. An invalid body answers 422
      `{errors}`. The form token is checked. Tests.
- [ ] An autosave PATCH goes through draft 09's version cooldown, so a
      burst of saves creates at most one version per 5 minutes. Test.
- [ ] The HTML Save button path (M2) still works and its tests pass.
- [ ] `autosave_controller.js` is ported and pinned in the importmap.
      Manual check, recorded in the PR: typing in a new post saves
      after 3 s, changes the URL to the edit URL, and shows Saved.
      Leaving with unsaved changes prompts.

## Tests
prose-swift `AppTests` for the JSON endpoint, plus a recorded manual
browser check for the JS.

## Out of scope
- Autosave for pages and newsletters.
- The full-screen `admin_editor` layout beyond what the controller needs
  (the top bar's status target).
