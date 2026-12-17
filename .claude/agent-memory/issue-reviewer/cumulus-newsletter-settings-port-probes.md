---
name: cumulus-newsletter-settings-port-probes
description: Review notes for #448 (prose-swift PR #57, newsletter settings, first prose-swift consumer of attachments) — read-only checklist for an upload-carrying settings page, the regex probe, and the gaps that recurred
metadata:
  type: project
---

#448 (2026-12-16): no Blocking, six Non-blocking. Read-only (the
orchestrator ran the gate); about 20 tool calls, one standalone `swiftc`
probe.

**Why:** #447, #449 and #450 are sibling ports that add uploads to the
same `SiteSetting`/storage bootstrap; the same questions come back.

**How to apply:**

- **Upload security lives in the framework, so read it there, not in the
  app.** `AttachmentStore.store` sniffs bytes and names the file
  `original.<sniffed ext>`; `AttachmentMiddleware` serves the sniffed type
  with `nosniff`. The app only needs `attach(_:to:of:save:)`, the
  `ValidationFailed` catch that restores the stored field, and a `purge`
  after a remove. Check those three and the remove-plus-new-file order.
- **Regex rules: probe them standalone instead of reasoning.** A
  ten-line `main.swift` with `try! Regex(#"…"#)` and `wholeMatch` compiles
  in seconds. `NavigationItem.httpURL` refuses leading/trailing space,
  mixed-case `javascript:`, tab in scheme, `//host`; accepts `HtTpS://`
  and zero-width space inside the host. `#[0-9a-fA-F]{6}` refuses trailing
  newline, combining marks, full-width and Arabic digits. `.format`
  whole-matches and passes blank.
- **"Every mail shows X" criteria against Prose parity:** Prose shows the
  header logo only in the `mailer` layout and the branded campaign;
  minimal (the default) and editorial never do. Grade met when the plan
  flagged it, but check the PR body's deviations list names it (it did
  not here).
- **Recurring gaps, all Non-blocking:** a sibling issue's plan comment
  goes stale when this PR changes shared deploy files (#450 still said
  "remount the `uploads` volume"; `gh issue view N --json comments`);
  `bin/demo-m1` not run although the Dockerfile and a boot-time refusal
  changed; a test that writes the repository's real `public/uploads/`.
- The `color-field` controller copies text to picker only for a valid
  hex, so any preview that reads the picker does not follow a cleared
  field. Look for this on #447's appearance colours too.

Related: [[cumulus-admin-pages-port-probes]],
[[cumulus-multipart-upload-probes]], [[cumulus-mailing-list-port-probes]].
