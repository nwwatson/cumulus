---
name: cumulus-port-layout-probes
description: How the prose-swift port PRs are reviewed (first one: #123 / prose-swift PR #4, clean) — the two-repo shape, byte-identity recipe vs prose-rails and the AppTemplate, Ruby-helper transcription checks, the tailwindcss rbenv-shim 137 trap, and the follow-ups that recur (unposted sibling-issue comments, uncommitted planner memory, SafeHTML prop trust)
metadata:
  type: project
---

Port issues (#120+) land in **two repos**: the code in
`/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift` (its own PR,
`bin/check` there is the gate, 65 tests at #123 with Mongo up) and a
cumulus PR carrying only `docs/plans/issue-N.md` + the M1 ledger tick.
The Rails source is `../prose-rails` (read-only copy, not a checkout).
The prose-swift checkout may already be on the PR branch — `git branch
--show-current` first; `git diff origin/master...<branch>` there.

**Recipe that settled #123 in one pass (2026-10-28, no Blocking):**

- `diff -r prose-rails/app/assets/tailwind prose-swift/app/assets/tailwind`
  and the same for `stylesheets`; `cmp` each `controllers/*_controller.js`;
  `diff -r cumulus/Sources/cumulus/AppTemplate/vendor prose-swift/vendor`
  for vendored Hotwire; `cmp public/icon.*`. All identical at #123. The
  declared non-identical file is `app/javascript/application.js`
  (`turbo-rails` → `@hotwired/turbo`, `lexxy` dropped).
- Transcribed helpers: read the Ruby (`site_helper.rb`, `typography.rb`,
  `appearance.rb`, `dark_theme.rb`, `meta_tags_helper.rb`,
  `application_helper.rb#author_link`) and `db/schema.rb` for column
  defaults (`body_font_size` is `1.13`, not `1.125`), then compare the
  pinned strings — the `<<~CSS` heredoc dedents, so the typography block
  is `:root {\n  --font-display: …` with two-space indents and a trailing
  newline before `</style>`.
- Theme raw values: `SiteSetting.ThemeMode` is `visitorChoice` (not
  `visitor_choice`); the inline script and the importer
  (`ProseImporter.swift` ~L334) must agree.
- Framework semantics worth re-checking per port PR: `RoutePath.query`
  takes `KeyValuePairs<String, String?>` and drops nils;
  `RequestLocal.value` traps on read-before-set, so every route must sit
  inside the `Group(before: LoadSiteContext())`.
- **`tailwindcss` on this machine is an rbenv shim that exits 137** —
  reproduced, so "release build not run" is a true claim, not laziness.
  Verify the `@import` chain by script instead: `application.css` imports
  `./components/_index.css`; loop the quoted names in `_index.css` and
  `test -f` each. macOS has no `timeout` binary in zsh — do not wrap.
- `@unchecked Sendable` / `nonisolated(unsafe)` grep over the diff.

**Findings that recur (all Should Fix, none Blocking):**

- The plan's "comment on sibling issues" step is left "drafted but not
  posted" — when a PR reshapes an AC prop shape (#123: `PostPage`
  `posts/hasMore` → `cards/nextPage/query` under #166), the next issue's
  implementer reads the stale AC unless the comment lands. Check the PR
  body for the phrase and `gh issue view N --comments`.
- Planner agent-memory edits sit uncommitted in the cumulus worktree
  (`git status` shows `M .claude/agent-memory/issue-planner/*`) outside
  the PR's single commit — they are lost with the worktree.
- A `SafeHTML?` prop on a component (PostCard `snippet`) moves the Rails
  `sanitize tags: %w[mark]` guarantee to a caller that does not exist yet;
  ask for a one-line contract comment on the prop.
- #166 workarounds (`PostPageCard`, `Today` in `app/helpers/`) are the
  accepted shape: comment names the issue, shows the clean form, says the
  type goes away. Grade on that, not on the missing ADR.

**Why:** the port is transcription at scale (~85 files) and the only
things that can be wrong are byte drift, Ruby-output misreads, and
process hand-offs between sibling issues; the three scripted checks above
cover the first two in under a minute.

**How to apply:** every `/port` review (#124 posts, #125 authors/
categories/pages, #126 feed/sitemap/robots, #127 deploy). #127 is the
first place the Tailwind release build actually runs (Docker `App assets
build`) — the `@import` chain's empirical check is owed there.
Related: [[cumulus-asset-pipeline-probes]], [[cumulus-named-slot-probes]],
[[cumulus-review-workflow]], [[cumulus-port-page-probes]] (#124: the
controller/view/head-helper checks that build on this recipe).
