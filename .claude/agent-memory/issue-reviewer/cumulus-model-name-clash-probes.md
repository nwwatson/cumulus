---
name: cumulus-model-name-clash-probes
description: Reviewing PR #337 (issue #331, ADR 0048 — Post route value renamed PostRoute, Prose-model-name guard in PublicTypeNameTests) — no Blocking; the checks that paid off and the two things found
metadata:
  type: project
---

PR #337 (#331, ADR 0048, 2026-12-09): code clean, no Blocking. Found: the
branch conflicted with `master` in two append-only docs files, and the
committed model-name list had one wrong spelling.

**Why:** a rename PR is graded by greps and by proving the new guard is not
vacuous; both are cheap, and the conflicts are invisible in a three-dot diff.

**How to apply:**

- **Append-only docs conflict whenever two PRs are open.** `docs/adr/README.md`
  and `docs/issues/m3/README.md` both conflicted (0047 landed on master
  first). `git merge-tree --write-tree --name-only origin/master HEAD` and
  `gh pr view N --json mergeable` show it in a second; a `...` diff never does.
- **A committed list "taken from prose-rails" gets diffed against prose-rails.**
  `grep -hE '^(class|module) ' ../prose-rails/app/models/*.rb | awk '{print $2}'`
  vs the Swift set: the file `youtube_video.rb` declares `YouTubeVideo`, the
  list said `YoutubeVideo` (camelised from the file name). The four concerns
  (`IdentityBacked`, `OembedAttachable`, `Publishable`, `Sluggable`) are
  top-level names too and are not in the list.
- **Wider intersection for honesty claims** ("no Prose model is called Get"):
  scan every `class|module` under prose-rails `app/` and `lib/` (278 names)
  and prose-swift's own top-level types (73) against the Cumulus public
  names (104 on this date). Only `Model` intersected.
- **Source-scan guards take `--skip-build` mutants.** The scanner reads
  `Sources/` at run time, so plant `public struct Tag {}` in a scratch file
  under each newly scanned directory (Queue, Assets, Testing) and run
  `swift test --skip-build --filter <test>`; 4 seconds, no rebuild. Do it in
  a throwaway worktree. A scanned directory that goes missing returns `[]`
  silently (`DriverBoundaryTests.swiftFiles`); only Core has a presence pin.
- A fresh worktree's first `swift test --filter` is a full build (about
  8 minutes); start it in the background before reading the diff.
- The generator's `GeneratorNames.reservedTypes` already refuses models named
  `Get`, `Group`, `Resource`, `Resources`, `Root`, `Namespace`; that is the
  other half of the "do other route values clash" answer.
- ADR message samples drift from the code by the leading slash
  (`PostRoute("unsubscribe")` in the ADR, `PostRoute("/unsubscribe")` printed).

Related: [[cumulus-type-name-pin-probes]], [[cumulus-routes-dsl-probes]],
[[cumulus-design-adr-review]].
