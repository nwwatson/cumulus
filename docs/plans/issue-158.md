# Issue #158: Importmap/vendoring review nits (follow-up from #117)

## Understanding

Three non-blocking nits from the #117 review (PR #157). Each is a small,
separate change. Planned against `origin/master` at `729ce1b`.

### Nit 1: vendor README vs committed bytes

The issue says `vendor/javascript/README.md`. That file does not exist and
must not: a test (`vendoredJavaScriptIsCopiedByteForByte`) asserts its
absence, because anything under `vendor/javascript/` is an asset. The
procedure lives at `Sources/cumulus/AppTemplate/vendor/README.md` (generated
apps get it as `vendor/README.md`). This plan reads the issue as meaning
that file. There is one copy of the vendored files and one README; no
second copy exists anywhere in the repo.

Probed on 2026-12-08:

- All three committed files end with exactly one LF (`};\n` for
  `turbo.min.js` and `stimulus.min.js`, `}\n` for `stimulus-loading.js`).
- Re-downloading the three URLs in the README at the versions in its table
  and deleting whole lines (jsDelivr's 6-line leading comment and the last
  line from turbo; the 3 leading `//= link` lines and the last line from
  stimulus) reproduces the committed files byte for byte (`cmp` clean for
  all three).
- jsDelivr's turbo build has no newline after its `//# sourceMappingURL=`
  line. stimulus-rails' `stimulus.min.js` does have one. In both, deleting
  the whole last line leaves the LF that ended the line before it.

So the committed bytes are what the procedure gives when lines are deleted
as lines. The procedure is ambiguous, not wrong: someone who trims the
preceding newline too (or whose editor strips the final newline) gets a
1-byte diff. **Decision: keep the committed bytes, amend the README to
state the trailing newline.** Changing the files would alter their digests
for no benefit.

The README is copied into generated apps but no test pins its content, and
it is not part of the byte-for-byte comparison (that covers the three `.js`
files only).

### Nit 2: `index.js` below the top level

`Importmap.resolve` (`Sources/CumulusAssets/Importmap.swift`) names a
`pinAll` file `<under>/<relative path without .js>`, except that a relative
path of exactly `index` becomes `<under>`. A nested
`controllers/nested/index.js` becomes `controllers/nested/index`.

importmap-rails 2.2.3 (the version in Prose's `Gemfile.lock`; source read
from the gem, `lib/importmap/map.rb`) does this:

- `module_name_from` removes `/(?:\/|^)index$/` from the extension-less
  relative path. Probed in Ruby: `index` → `` (so the name is `under`),
  `nested/index` → `nested`, `reindex` → `reindex`, `a/reindex` →
  `a/reindex`, `index/index` → `index`, `nested/index/x` unchanged.
- `find_javascript_files_in_tree` sorts the absolute paths as strings and
  `expand_directories_into` assigns into a hash, so when two files map to
  one name the later path in sort order wins. `nested.js` sorts before
  `nested/index.js` (`.` is 0x2E, `/` is 0x2F), so `nested/index.js` wins.

**Decision: match importmap-rails (strip `/index` at any depth), with unit
tests.** Reasons: the change is three lines in one pure function; ADR 0011
decision 4 already says "`index.js` maps to `<under>` itself, as in
importmap-rails", so matching is the ADR's stated intent; and no app is
affected (prose-swift, the app template and the fixtures each have only a
top-level `controllers/index.js`).

One thing the change introduces that the issue does not mention: today two
files under one `pinAll` can never map to the same name. After the change
`nested.js` and `nested/index.js` both map to `<under>/nested`. `resolve`
iterates a `Set`, so without a tie-break the winner would differ from run
to run. The plan adds a deterministic tie-break that matches importmap-rails
(`nested/index.js` wins) and pins it.

### Nit 3: stale comment

`Sources/CumulusCore/Assets/AssetsCommand.swift` line 26:
`/// Where to look for `tailwindcss` after `bin/tailwindcss`; tests scrub it.`
The only test that touches it (`buildCommandWithoutBinary` in
`Tests/CumulusCoreTests/AssetsTests.swift`) assigns `command.path = ""`.
"scrub" becomes "override".

## Milestone

M1 (Prose public read path), which is closed. This is a follow-up filed
against it: `docs/issues/m1/README.md` line 133 has an unticked box for
#158 under "Follow-ups filed during M1". The PR ticks it.

The Prose need is the one #117 served: Prose's `import "controllers"` and
its vendored Turbo/Stimulus through an importmap with no Node. Nothing here
is needed by Prose's current layout; the issue says so and asks for the
fixes while the code is fresh.

## ADR Coverage

No new API surface. `Importmap.Pin.pinAll(from:under:preload:)` keeps its
signature. The behaviour change is covered by ADR 0011 decision 4, which
says `index.js` maps "as in importmap-rails". Do not edit ADR 0011.

## Files to Touch

- `Sources/CumulusAssets/Importmap.swift` — in `resolve`, the `.directory`
  arm: strip a trailing `/index` at any depth and make same-name matches
  deterministic. Update the `pinAll` doc comment to state the rule and the
  collision rule.
- `Tests/CumulusAssetsTests/ImportmapTests.swift` — two new `@Test` cases
  in the existing `Importmap` suite (named under Test Strategy).
- `Sources/cumulus/AppTemplate/vendor/README.md` — state that lines are
  deleted whole and each file ends with exactly one newline; add a
  one-line check. No change to the table or the `curl` lines.
- `Tests/CumulusCLITests/NewCommandTests.swift` — one new `@Test` placed
  directly after `vendoredJavaScriptIsCopiedByteForByte`, pinning the
  trailing newline of the three files and the README sentence.
- `Sources/CumulusCore/Assets/AssetsCommand.swift` — line 26, "scrub" →
  "override". Comment only.
- `docs/issues/m1/README.md` — tick the #158 box (line 133).

Not touched: the three files under
`Sources/cumulus/AppTemplate/vendor/javascript/` (bytes stay as they are),
`docs/adr/0011-…`, `.claude/skills/cumulus-conventions/SKILL.md`,
`Sources/cumulus/AppTemplate/README.md`.

### Overlap with open PRs (checked 2026-12-08)

- #264 and #276 touch none of the files above.
- #266 edits `Tests/CumulusCLITests/NewCommandTests.swift` in two hunks
  (around lines 183 and 513). The new test here goes at about line 450,
  between them, so the hunks do not overlap; expect a clean merge either
  way. If it does conflict, keep both sides.
- `Sources/cumulus/AppTemplate/vendor/README.md` is a template file, so
  this counts as a CLI-generator change for the extra gate (see step 6),
  but no open PR touches it.

## Order of Operations

0. Branch from current `origin/master` (`git fetch origin master` first).
   Confirm `docs/issues/m1/README.md` still has `- [ ] #158`.

1. **Nit 3.** In `Sources/CumulusCore/Assets/AssetsCommand.swift` change the
   doc comment on `AssetsBuildCommand.path` so it ends "tests override it."
   Verify: `grep -n "scrub" Sources/CumulusCore/Assets/AssetsCommand.swift`
   prints nothing.

2. **Nit 2, code.** In `Importmap.resolve`, `.directory` arm:
   - Name rule. With `relative` being the logical path minus the prefix and
     minus `.js` (already computed; keep the `guard !relative.isEmpty`):
     `relative == "index"` → `pin.name`; `relative` ends with `/index` →
     `pin.name + "/" +` relative without those 6 characters; otherwise
     `pin.name + "/" + relative` as today. Only an exact final path
     component `index` is stripped: `reindex` and `nested/reindex` keep
     their names, `index/y` keeps its name.
   - Tie-break. Keep each match's logical path beside its entry and sort
     matches by name, then by logical path (plain `<` on `String`), before
     calling `add`. `add` already drops an earlier entry of the same name,
     so the greater logical path wins: `nested/index.js` over `nested.js`.
     Sort on the logical path, not on `servedPath(logicalPath)`.
   - Do not add an `AssetError` case for the collision. importmap-rails
     reports nothing; neither do we.

3. **Nit 2, doc comment.** Rewrite the first paragraph of the `pinAll` doc
   comment so it states, in this substance:
   - every `.js` file under `directory` is pinned as `<under>/<path>`;
   - an `index.js` names its directory at any depth: directly in
     `directory` it is `<under>` itself, `nested/index.js` is
     `<under>/nested`;
   - when `nested.js` and `nested/index.js` both exist, `nested/index.js`
     is the one pinned;
   - both rules are importmap-rails' (`pin_all_from`).
   Keep the existing "Rails analogue" paragraph. Every statement in the
   comment must be one the tests in step 4 pin.

4. **Nit 2, tests.** Add the two tests under Test Strategy to
   `ImportmapTests`. Run `swift test --filter ImportmapTests`. Then the
   mutant check: revert only the name rule and confirm the first new test
   fails; revert only the tie-break (sort by name alone) and confirm the
   second new test fails. Restore.

5. **Nit 1.** In `Sources/cumulus/AppTemplate/vendor/README.md`, after the
   "Then strip what the app does not serve:" list and before "Finally bump
   the versions…", add a short paragraph saying:
   - delete those lines whole and change nothing else;
   - each file ends with exactly one newline (the one that ended the line
     before the removed `sourceMappingURL` line);
   - a check: `tail -c 1 <file> | xxd -p` prints `0a`;
   - at the versions in the table, the procedure reproduces the committed
     files byte for byte.
   The wording must include the literal phrase `exactly one newline` (the
   new test pins it). Before keeping the last bullet, re-run the proof if
   the network is available: download the three URLs into a scratch
   directory, `sed '1,6d;$d'` on turbo, `sed '1,3d;$d'` on stimulus,
   nothing on stimulus-loading, and `cmp` each against the committed file.
   All three compared clean on 2026-12-08. If the network is unavailable,
   keep the bullet and say in the PR body that the planner's probe is the
   evidence. Do not put the `sed` line counts in the README: the length of
   jsDelivr's header is not a stable fact. Avoid the strings `--force` and
   `--prune` anywhere in the file
   (`generatedFilesNeverPassPruneOrForce` scans every generated file).
   Then add the `NewCommandTests` test from Test Strategy.

6. Tick `- [x] #158` in `docs/issues/m1/README.md`. Run `swift format`
   (repo `.swift-format`), then `bin/check`, then, because a template file
   changed, `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.
   State both results in the PR body. Commit message body: "Serves M1
   (follow-up from #117)."

## Test Strategy

Swift Testing throughout. No goldens, no MongoDB, no generator output
changes other than the README text.

**New, in `Tests/CumulusAssetsTests/ImportmapTests.swift`, suite
`Importmap`:**

1. `@Test("an index.js names its directory at any depth")`
   `func nestedIndex()`. Map:
   `[.pinAll(from: "app/javascript/controllers", under: "controllers")]`.
   Logical paths: `controllers/index.js`, `controllers/nested/index.js`,
   `controllers/nested/deep/index.js`, `controllers/nested/x_controller.js`,
   `controllers/reindex.js`, `controllers/nested/reindex.js`,
   `controllers/index/y.js`. `servedPath` is the file's existing `plain`.
   Expect `imports.map(\.name)` to equal exactly, in this order:
   `controllers`, `controllers/index/y`, `controllers/nested`,
   `controllers/nested/deep`, `controllers/nested/reindex`,
   `controllers/nested/x_controller`, `controllers/reindex`.
   Expect the entry named `controllers/nested` to have path
   `/assets/controllers/nested/index.js`, the entry named
   `controllers/nested/deep` to have path
   `/assets/controllers/nested/deep/index.js`, and `problems` to be empty.
   The `reindex` and `index/y` rows are the negative controls: a
   `hasSuffix("index")` implementation fails on them.

2. `@Test("nested/index.js wins over nested.js, as in importmap-rails")`
   `func indexBeatsSibling()`. Same map. Logical paths: for each of eight
   letters `a`…`h`, both `controllers/<l>.js` and
   `controllers/<l>/index.js` (16 paths). Expect exactly eight imports,
   named `controllers/a` … `controllers/h` in that order, each with path
   `/assets/controllers/<l>/index.js`. Eight pairs because `resolve`
   iterates a `Set` whose order changes per process: with one pair, an
   implementation with no tie-break passes half the time; with eight it
   passes about once in 256 runs.

**New, in `Tests/CumulusCLITests/NewCommandTests.swift`, suite
`cumulus new`, directly after `vendoredJavaScriptIsCopiedByteForByte`:**

3. `@Test("vendored JavaScript ends with one newline, as vendor/README.md says")`
   `func vendoredJavaScriptEndsWithOneNewline()`. Reads from
   `AppGenerator.templateRoot()` (no generation needed). For each of
   `turbo.min.js`, `stimulus.min.js`, `stimulus-loading.js` under
   `vendor/javascript/`: the last byte is `0x0A` and the byte before it is
   not `0x0A`. And `vendor/README.md` contains `exactly one newline`.
   Together with the existing byte-for-byte test this ties the README's
   claim to the bytes generated apps receive.

**Existing tests that must stay green unchanged:**

- `ImportmapTests.resolves`, `autoload`, `otherRoots` and
  `ImportmapTagsTests` (`links.count == 8`, `imports.count == 9`): none of
  their candidates has a nested `index.js`, so names and order do not move.
- `AssetsTests` line 505 (`"controllers":"/assets/controllers/index.js"`).
- `NewCommandTests.vendoredJavaScriptIsCopiedByteForByte` (bytes
  untouched) and `generatedFilesNeverPassPruneOrForce`.

No existing test or golden changes. If one does, something outside the
plan moved; stop and find out why.

## Non-Goals

- Changing the bytes of any file under `vendor/javascript/`, or bumping
  Turbo/Stimulus versions.
- Moving the README into `vendor/javascript/` to match the issue's
  spelling. A test forbids it.
- A new `AssetError` for the `nested.js` / `nested/index.js` collision, or
  a log line for it.
- Pinning `.jsm` files. importmap-rails globs `*.js{,m}`; Cumulus pins
  `.js` only. That is an existing difference outside this issue; file a
  follow-up only if an app needs it.
- Editing ADR 0011 (accepted ADRs are not edited for nits) or adding the
  rule to `.claude/skills/cumulus-conventions/SKILL.md` (open PRs #264,
  #266 and #276 all edit that file; the doc comment is the stated home).
- The two findings the issue lists as out of scope: `.dockerignore` in the
  template (#119) and `Tailwind.runToCompletion` duplicating
  `Sources/cumulus/Subprocess.swift`.
- Any change to `AssetsBuildCommand` beyond the one comment word.
- Any other template file under `Sources/cumulus/AppTemplate/` or
  `Sources/cumulus/AuthTemplate/`.

## Risks

- **Behaviour change for nested `index.js`.** An app that imported
  `controllers/nested/index` would have to import `controllers/nested`.
  No such app exists (prose-swift, the template and the fixtures were
  checked). Say so in the PR body.
- **Set iteration order.** The collision test can pass by luck against a
  wrong implementation in a single run; the eight pairs and the mutant
  check in step 4 are what make it a real pin.
- **Merge with #266** in `NewCommandTests.swift`: separate hunks, low risk.
- **Linux.** Nothing here is platform-specific (pure string code, byte
  reads). No container probe is needed.

## Complexity Assessment

low — one three-line rule change plus a sort key in a pure function, three
small tests, one README paragraph, one comment word and one ledger tick.
