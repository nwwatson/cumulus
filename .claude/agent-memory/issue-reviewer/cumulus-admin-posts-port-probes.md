---
name: cumulus-admin-posts-port-probes
description: How the #218 admin posts port (prose-swift PR #13 + cumulus PR #256) was reviewed, no Blocking — Rails-oracle differential recipe, the slug-`new` routing hole in slug-keyed Resources, the layered-sanitize mutant blind spot, and what the request probes showed
metadata:
  type: project
---

#218 (2026-12-07): no Blocking, two Should Fix. About 25 minutes: one cold
build (100 s), one probe suite, one oracle run, nine mutants.

**Why:** later admin ports (pages, categories, tags) reuse the same
slug-keyed `Resources`, the same sanitize-then-derive save and the same
oracle; the two findings will recur there.

**How to apply:**

- **A slug-keyed `Resources` with `new` loses the record whose slug is
  `new`.** routing-kit's trie takes the literal `new` at that segment and
  does not go back, so `GET /admin/posts/new/edit` is 404 while PATCH and
  DELETE to `/admin/posts/new` still reach the record. Rails serves all
  three. Title "New" or "New!" gives that slug. Probe this on every
  resource keyed by a user-chosen string (`edit` is not affected). No
  cumulus issue existed for it on 2026-12-07; check before citing one.
- **Three sanitize calls hide each other.** With `apply`'s call and the
  first call in `deriveBodyFields` both removed, all 69 posts tests
  passed: the last call still cleans the stored body, and `PlainText`
  skips `script`/`style` by itself. An "X happens before Y" criterion
  needs an input where raw and clean derive differently: a named
  reference (`caf&eacute;`) or a heading inside a comment. Mutate the
  layers together, not one at a time.
- **The Rails oracle runs here and is cheap.**
  `script/rails-oracle/post_derivations.rb` under
  `~/.local/share/mise/installs/ruby/4.0.10/bin/ruby` with
  `LC_ALL=en_US.UTF-8`. Two uses: regenerate `cases.json` into the
  scratchpad and `cmp` (proves the fixture is the oracle's, not typed by
  hand), and a differential: a probe test writes
  `{name: {html, plain, words, toc}}` JSON for extra bodies (sanitized
  first), `jq 'map_values(.html)'` feeds the oracle, python compares.
  23 extra bodies gave one difference: a block inside `<p>`
  (`<p>a<div>b</div>c</p>`), which Nokogiri's HTML5 parser re-parents and
  the canonical tree does not. Nit only.
- **Measured fine, no need to repeat:** `>` and `"` in attribute values
  (the serializer escapes both, so the byte scanner's `firstIndex(of:
  ">")` is sound); generated anchors always pass `isHeadingID`; CRLF from a
  textarea (the form decoder turns it into LF; resave is byte-stable); a
  body starting with newlines survives the textarea's eaten first newline;
  `datetime-local` without seconds decodes; forged enum, date or id gives
  400 JSON, not 500; a dangling `categoryID` renders everywhere; odd
  `?search=` strings are 200; NUL is dropped by the sanitizer.
- **Survivors:** dropping `\.id != id` from the slug uniquifier (no test
  clears the slug on update).
- `app.testing()` does not apply the 1 MiB form body limit; a 1.26 MB
  body was accepted in-process. Do not read that as the production limit.
- Process was clean: follow-ups filed (#253 with a ledger box, #254, #255,
  prose#349), the #213 evidence comment posted, PR bodies matched the
  code. Baseline `bin/check`: 277 tests, only the two known
  `PagesControllerTests.swift:122-123` failures.

Related: [[cumulus-admin-layout-port-probes]], [[cumulus-auth-port-probes]],
[[cumulus-port-page-probes]], [[cumulus-rendered-form-probes]],
[[cumulus-routes-dsl-probes]].
