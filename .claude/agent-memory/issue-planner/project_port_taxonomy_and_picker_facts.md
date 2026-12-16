---
name: cumulus-port-taxonomy-and-picker-facts
description: Facts read or probed while planning #444 (categories admin, tag picker, RequireAdmin) that later prose-swift admin ports reuse — an id-array form field must render in stored order, the shared post-form test helper cannot carry repeated names, an HTML template element compiles, JS lib imports issue bodies miss, importmap is absent from whole-document pins
metadata:
  type: project
---

Planned 2026-12-16 (cumulus 47b4ea8, prose-swift f46546b). Nothing was built; re-check before citing.

- **An ordered id array (`Post.tagIDs`) behind a form must be printed in stored order.** Rails partials print selected items in name order, harmless for a join table; here the first save would reorder the array. Check this for any join-table-to-array port.
- **Adding an optional array field to `Post.Draft` flips existing tests**: `AdminPostsTests.submitted` builds a `[String: String]` from fixed `formFieldNames`, so it cannot carry a repeated name (`tagIDs[]`, `mailingListIDs[]`); a test pinning "a save leaves X alone" then fails unless the helper appends the page's values. `RenderedForm`'s subscript returns one value; tests read repeated inputs by regex (`MailingListFixtures.boxes`).
- **Probed with the template compiler:** an HTML `<template>` element with children, `class={ a ? "…" : "…" }`, `min-h-[38px]`, and `Create "<span></span>"` all compile. A compiler binary newer than the last `Sources/CumulusTemplates` commit sat in `prose-swift-456/.build/out/Products/Debug/`.
- **Issue bodies list a Stimulus controller but not its `lib/` imports.** `tag_select_controller.js` needs `lib/click_outside` and `lib/listbox` (not in the port); `custom_select_controller.js` also uses `lib/listbox`. Grep the controller's imports against `app/javascript/lib`.
- **Whole-document view pins render without the importmap**, so new JS files move no pin; `AppTests` "every local pin is served" covers them. A new control in `post_settings_fields.html` moves the new-page and edit-page pins in `AdminPostsViewTests`.
- `Category` and `Tag` had no validations or slug hook before #444 (only the slug index); seeds write with `firstOrInsert` (no validations). Rails has no unique index on either name.
- `RequireAdmin` did not exist before #444/#446; it reads `Current.user`, so it nests inside the `RequireAuthentication` group. `AdminBrowser.makeUser`/`signIn` now take `role:` (an older note here said they were fixed to one admin).
- An issue body's API sketch can be overridden by its own "Changes from the accepted M5 ADRs" tail: #444 sketched `.redirect(to:json:)`, ADR 0070 decision 9 makes it `JSONResponse` via `any WriteResponse`.
- ADR numbers to cite: `updateAll` is ADR 0046 (0061 is readonly fields); a unique index's refusal surfacing as the rule's error is ADR 0026 §6.
- The coordinator may fast-forward the prose-swift worktree mid-plan; re-diff the files you read (`git diff <old> HEAD --stat`).

**Why:** each changed a file, a test or a decision in the #444 plan.

**How to apply:** #446, #447-#449, #450 and any port adding a field to the post form or an admin-only screen. Related: [[cumulus-port-admin-twin-facts]], [[cumulus-port-editor-layout-facts]], [[port-visibility-facts]], [[cumulus-response-header-gap]].
