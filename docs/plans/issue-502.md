# Issue #502: Core: multipart reader follow-ups from the #490 review (coalesced writes, stream-drop tests, edge shapes)

Planned 2026-12-16 against `origin/master` 977ea6b (after #437, PR #521, merged).
Vapor 4.122.1, MultipartKit 4.7.1 (`Package.resolved`).

## Understanding

Nine small follow-ups to the multipart reader that #436 (PR #490) shipped: six
unticked criteria in the issue body and three notes in the issue comment
(https://github.com/nwwatson/cumulus/issues/502#issuecomment-7787943900). None
changes what a well-formed browser upload does. The work is tests, doc
comments, one display-name rule, one ADR amendment note and one skill line.

Every item was checked against the current code. All still apply. #437 changed
only the type doc comment of `UploadedFile.swift`; `displayName` is unchanged,
but it now has two more callers (see item 4).

| # | Item | State on master | Work |
|---|---|---|---|
| 1 | Coalesced writes | Done (dc491b1): `EventLog.body` merges, `carriageReturnsAreCoalesced` pins it | None |
| 2 | Running-server rows for a stream dropped part-way | Missing | Three test rows |
| 3 | Two cross-type shapes | Both decode as `nil`, undocumented, unpinned | **Owner decision**; recommendation: document and pin |
| 4 | `.` and `..` as filenames | `("..", "..")` still pinned | Code change, test rows, docs |
| 5 | Disconnect docs | `MultipartBody.swift:110-111` still says "(a client that went away)" | Doc comment |
| 6a | Body ending `…\r\n--x\r\n--x--` | Unpinned | Test rows |
| 6b | Part with only `filename*=` | Undocumented, unpinned | Test, doc. **The issue's wording is wrong; see below** |
| 6c | SKILL.md `_method` line | `SKILL.md:681` still says "in a URL-encoded body only" | One line |
| 7 | `EventLog.drain()` capacity | No test | One test, one internal accessor |
| 8 | Memory-bound sentence, six sites | Identical in six sites, omits the per-chunk copies | Reword six sites identically |
| 9 | ADR 0069 line 470 | Still "the text parts plus one chunk" | Dated amendment note |

### Finding that contradicts the issue: `filename*=` is a file part, not a text part

The issue (and the review nit) says a part with only `filename*=` "is read as a
text part". The source says otherwise.
`.build/checkouts/vapor/Sources/Vapor/HTTP/Headers/HTTPHeaders+ContentDisposition.swift:58-59`
sets `filename` from a `filename*` parameter, and `Reader.begin()`
(`MultipartBody.swift:353-354`) treats any non-nil `filename` as a file part.
Vapor's directive parser, run standalone on
`form-data; name="a"; filename*=UTF-8''caf%C3%A9.png`, gave
`name="a"`, `filename="UTF-8''caf%C3%A9.png"`. (The parser file was copied into
a script; the `ContentDisposition.init` switch was retyped from the lines
above. The real reader was not run.) This also matches the #436 plan's own
probe ("comes back undecoded as the filename").

So the expected behaviour is: **a file part, spooled, whose display name is the
raw, undecoded parameter value**. The plan pins that with a test through the
real reader and documents what the test shows. If the test shows a text part
after all, document that instead and say so in the PR body. Either way the PR
body must state that the issue's sentence was checked and which way it fell.

### Owner decision: the two cross-type shapes (item 3)

Recommendation: **document both and pin them** (do not refuse). Reasons:

- It is the smallest change that meets the criterion, and the issue says
  neither shape is a correctness bug.
- Both are consistent with the headline rule "a blank value is `nil` for an
  optional field only". The required forms are already refused as
  `invalid(field:)`.
- Refusing reaches into the decoder path that URL-encoded forms share. The
  decoder cannot tell a multipart body with no file parts from a URL-encoded
  body (`files` is empty in both), so refusing a blank text part for
  `UploadedFile?` would also turn URL-encoded `avatar=` from `nil` into a 400.
  The issue does not ask for that.

What refusing would cost, if the owner prefers it (probed on Swift 6.4.4 with a
stub container): a single generic `decodeIfPresent<T>` on `Keyed` is called only
for non-primitive types (`UploadedFile?`, `URL?`, enums). `String?`, `Int?` and
`Bool?` go through the standard library's typed defaults, which call
`decodeNil(forKey:)`. So refusing both needs (a) a generic `decodeIfPresent`
that reproduces the default for every other type, and (b) `decodeNil` returning
`false` for an empty file input so the typed optionals fall into `decodeFile`'s
mismatch. About 20 lines in `FormDecoder.swift`, covered by the existing
`FormDecodingTests` table and its multipart twin. If the owner chooses this,
steps 4 and the doc text in step 5 change; nothing else in the plan does.

The plan below is written for "document and pin".

## Milestone

M5 (PRD §5, "Rails Prose can be turned off"). The pulling Prose need is the one
behind #436 and #437: Prose's uploads (post featured image, avatar, email logo,
OG image) go through this reader on unauthenticated-reachable write routes.
This issue tightens the tests and docs of that reader; it adds no feature.

## ADR Coverage

**No new API surface.** Nothing public is added or renamed. The one behaviour
change (`.` and `..` become `upload`) narrows the existing display-name rule of
ADR 0069 decision 5 ("Filenames"), under which a name is never a path.

The ADR is touched only by dated amendment notes, in the form ADR 0040 already
uses (`*Amended 2026-12-16 (#502): …*`), with the accepted text left as it is:

- Required (owner's instruction): the memory bound in decision 4, line 470.
- Proposed, same form, **owner may drop either**: one note at "Filenames"
  (line 546-550) for `.`/`..`, and one at the `UploadedFile` paragraph
  (line 516-521) for the two blank shapes. Without them the ADR's text is
  incomplete, not wrong.

If the owner chooses "refuse" for item 3, that is still no new API, but the
URL-encoded `avatar=` change should be named in the amendment note.

## Files to Touch

- `Sources/CumulusCore/Forms/MultipartBody.swift` — `read`'s doc comment: the
  disconnect sentence (item 5) and the memory sentence (item 8); `Reader.begin()`'s
  comment gains the `filename*` line (item 6b); `EventLog` gains an internal
  read-only `capacity` (item 7).
- `Sources/CumulusCore/Forms/UploadedFile.swift` — `displayName` maps `.` and
  `..` to `upload` (item 4); the `filename` doc comment states that and the
  `filename*` rule (6b); the type doc comment's "a text part sent for this
  field is invalid" gains the blank exception (item 3).
- `Sources/CumulusCore/Forms/Request+Form.swift` — `req.form`'s doc comment
  states the two cross-type shapes (item 3).
- `Sources/CumulusCore/Forms/FormDecoder.swift` — comment only: the header
  comment's "a text value under an `UploadedFile` field is a type mismatch" and
  `decodeNil`'s comment name the blank cases. No code change under the
  recommendation.
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — memory sentence on
  `formBodyLimit` (item 8).
- `Sources/CumulusCore/Routing/PostRoute.swift` — memory sentence on
  `acceptingUploads` (item 8).
- `Sources/CumulusCore/Routing/Member.swift` — same.
- `Sources/CumulusCore/Routing/Resource.swift` — same.
- `Sources/CumulusCore/Routing/Resources.swift` — same.
- `Tests/CumulusCoreTests/MultipartRequestTests.swift` — the three
  running-server rows (item 2).
- `Tests/CumulusCoreTests/MultipartDecodingTests.swift` — filename rows (4),
  cross-type pins (3), `--x\r\n--x--` rows (6a), `filename*` pin (6b), the
  drain-capacity test (7), a comment on `failingStreamRemovesFiles` (5).
- `docs/adr/0069-attachments-storage-and-image-variants.md` — amendment notes
  only (item 9, plus the two proposed).
- `.claude/skills/cumulus-conventions/SKILL.md` — line 681 (item 6c).
- `docs/issues/m5/README.md` — tick `- [ ] #502` (line 453).

Not touched: `Tests/CumulusCoreTests/MultipartTestSupport.swift` (the fixture
already builds every body needed through `hasDisposition: false` and
`extraHeaders`), `AttachmentStore.swift`, `UploadRoute.swift`.

Leave alone: the two modified files under `.claude/agent-memory/issue-reviewer/`.
They belong to another session; stage explicit paths, never `git add -A`.

## Order of Operations

Each step is verifiable alone with
`swift test --filter MultipartDecodingTests` or `--filter MultipartRequestTests`
(run heavy commands through
`/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label> <command>`).

1. **`.` and `..` (item 4).** In `UploadedFile.displayName`, after the name is
   built, return `upload` when it is empty or exactly `.` or `..`. The test is
   on the finished name, so `a/..`, `..\.` and `.\u{0}.` (controls removed,
   leaving `..`) are covered too. Update the two doc comments (`filename`
   property, `displayName`). In `filenameIsNotAPath`, change `("..", "..")` to
   `("..", "upload")` and add `(".", "upload")`, `("a/..", "upload")`,
   `(".\u{0}.", "upload")`, and the negative controls `("...", "...")`,
   `(".png", ".png")`, `("..png", "..png")`.
   Note for the PR body: `AttachmentStore.store(_:filename:accepting:)` and
   `storePrivate` call `displayName` (lines 142, 162), so they get the rule too.
   That is intended.

2. **`filename*` (item 6b).** Add `filenameStarIsAFilePart` to
   `MultipartDecodingTests`: one part built with
   `Part(name: nil, filename: nil, contentType: "image/png", body: [1, 2, 3], hasDisposition: false, extraHeaders: [#"Content-Disposition: form-data; name="avatar"; filename*=UTF-8''caf%C3%A9.png"#])`.
   Expected: `body.textParts` is empty; `body.files["avatar"]` is `.file` with
   `byteCount == 3` and `filename == "UTF-8''caf%C3%A9.png"`; one spool file.
   Then write the doc line where the test's result says: on
   `UploadedFile.filename` ("A `filename*=` parameter (RFC 5987) is not decoded:
   its raw value is the name. Browsers do not send one in a form.") and in
   `Reader.begin()`'s comment. If the test shows a text part, stop, write the
   doc to match the test, and report it.

3. **`--x\r\n--x--` (item 6a).** Add `emptyDelimiterLineBeforeTheClose` to
   `MultipartDecodingTests`. Body: one text part `name=Ada` as
   `MultipartFixture.body` writes it, with its final `--x--\r\n` replaced.
   - Ending `\r\n--x\r\n--x--` (no CRLF): read, `textParts` is exactly
     `[("name", "Ada")]`, no files, spool empty. Run it whole, split at every
     offset, and one byte at a time (as `everySplitPointGivesTheSameBody` does).
   - Ending `\r\n--x\r\n--x--\r\n`: expected `FormError.unreadable`, because the
     parser is in its header-name state and CR is not a header-name byte
     (`MultipartParser.swift:170-183`). This is from reading the parser, not
     from a run; if the test shows it is accepted, pin that and report it.
   A comment on the test says why it exists: a completed last part does not
   prove the parser reached the end of the body, and no data is lost.

4. **Cross-type shapes (item 3, recommendation).** Add
   `blankCrossTypeShapesAreNil` to `MultipartDecodingTests`, using the existing
   `OptionalFileDraft`, `RequiredFileDraft` and `TextDraft`:
   - multipart `name=Ada` + blank text part `avatar`: `OptionalFileDraft.avatar == nil`;
     `RequiredFileDraft` throws `invalid(field: "avatar")`;
   - URL-encoded `name=Ada&avatar=`: the same two answers
     (`FormDecoder.decode(_:fromURLEncoded:)`);
   - multipart `title=T`, `featured=1` + `emptyFile("subtitle")`:
     `TextDraft.subtitle == nil`; the same with `emptyFile("count")`: `count == nil`;
   - `emptyFile("title")` (required `String`): `invalid(field: "title")`;
     `emptyFile("featured")` (required `Bool`): `invalid(field: "featured")`;
   - spool empty after each.
   All of these are what the code does today by reading `decodeNil` and
   `decodeFile` (`FormDecoder.swift:253-301`); none should need a code change.
   If one fails, stop: the trace in this plan is wrong and the doc text below
   would be too.

5. **Docs for item 3.** In `req.form`'s doc comment, extend the file bullet
   (lines 51-55) with: a blank text part sent for an `UploadedFile?` field, and
   an empty file input sent for an optional field of any other type, are each
   `nil`, as a blank value is; for a required field each is
   ``FormError/invalid(field:)``. Make the matching edits in `UploadedFile`'s
   type comment (lines 23-25) and the two `FormDecoder.swift` comments.

6. **Disconnect docs (item 5).** Rewrite the sentence at
   `MultipartBody.swift:110-112`. What it must say:
   - when a client goes away, Vapor ends the stream cleanly
     (`HTTPServerRequestDecoder.channelInactive`, lines 181-188 in 4.122.1), so
     `chunks` does not throw; the end check below refuses the body as
     ``FormError/unreadable``, and that check is the only thing between a
     dropped connection and a half-written file reaching an action;
   - an error `chunks` does throw (Vapor forwards a channel error through
     `errorCaught`) is rethrown;
   - whatever is thrown, the spool files are removed first (unchanged).
   Add a doc comment to `failingStreamRemovesFiles` saying it tests the rethrow
   path, which a dropped connection does not take; the "cut" rows are the proof
   for that.

7. **Drain capacity (item 7).** Add to `EventLog`:
   `/// The event list's allocated capacity, for the tests.` `var capacity: Int { events.capacity }`.
   Add `drainFreesTheEventList` under "Body events" in `MultipartDecodingTests`:
   listen to a `MultipartParser(boundary: "x")`, execute `--x\r\n` followed by
   2,000 header lines `a: b\r\n`, then
   `#expect(log.capacity >= 2_000)` (the positive control: without it a log
   that never grew would pass), `#expect(log.drain().count == 2_000)`,
   `#expect(log.capacity == 0)`.
   Probed on 6.4.4: after `events = []` capacity is 0; after
   `removeAll(keepingCapacity: true)` it stayed 3,071, also when the returned
   copy still shares the buffer. Mutant check before committing: change
   `drain()` to `removeAll(keepingCapacity: true)`, see the test fail, restore.

8. **Running-server rows (item 2).** Add one parameterised test to
   `MultipartRequestTests`, after `longPartHeaderIs400` and shaped like it
   (`withUploadRoutes(UploadRoutes.self)`, `app.testing(method: .running(port: 0))`,
   `formTokenBrowser(tester)`, POST `/avatars`, route limit 4 MB). Rows:
   - `"413: 1.2 MiB of text after a 1 MB file, 3 MB in all"`:
     `avatarForm(size: 1_000_000, after: [text("bio", 1_258_291 × "a"), file("other", bytes: …)])`
     with the last file sized so the body is about 3,000,000 bytes. Expect 413.
     `Content-Length` is under the limit, so only the reader's text cap, reached
     after the spooled file, can answer it.
   - `"400: a syntax error after a 1 MB file, 2 MB still to come"`:
     `avatarForm(size: 1_000_000)` without its final `--x--\r\n`, then `--xZ`,
     then 2,000,000 filler bytes. A delimiter followed by a byte that is neither
     CR nor `-` is the parser's `Error.syntax` (`MultipartParser.swift:230-237`).
     Expect 400 with `FormError.unreadable.reason`.
   - `"400: a 2 MB body cut 5 bytes short"`: `avatarForm(size: 2_000_000).dropLast(5)`.
     Expect 400 with `FormError.unreadable.reason`.
   Each row then asserts `log.all.isEmpty` (no action ran),
   `spoolContents(spool).isEmpty`, and that `GET /avatars` answers 200. Assert
   each body's size is over 1 MB and at most the route's limit, so a later edit
   cannot shrink a row back to a single collected read.

9. **Memory sentence (item 8).** Replace the sentence in all six sites with
   exactly this text, re-wrapped to each site's margin:

   > In memory it costs at most 1 MiB of text parts and file-part names and
   > types, plus 16 KiB of header bytes for the part being read, plus Vapor's
   > buffered chunks (high-water mark 20), plus the reader's own copies of the
   > chunk it is handling: a few times that one chunk's size, whatever the
   > route's limit, freed before the next chunk is read.

   "A few times" is deliberate. The copies are `completionCuts`' array
   (`MultipartBody.swift:290`), `count`'s `carry + chunk` array until the close
   is found (`:310`), and the merged body buffer (`:209`), whose capacity grows
   by doubling. A fixed multiple was not measured, so none is stated.
   Verify identity (dry-run on master printed one line with count 6):

   ```sh
   for f in Sources/CumulusCore/Forms/MultipartBody.swift Sources/CumulusCore/Routing/{Cumulus+Routes,PostRoute,Member,Resource,Resources}.swift; do
     sed 's|^ *///||' "$f" | tr '\n' ' ' | tr -s ' ' | grep -o 'In memory it costs[^.]*\.'
   done | sort | uniq -c
   ```

10. **ADR 0069 (item 9).** After "Peak memory per upload request is the text
    parts plus one chunk." (line 470), insert, leaving that sentence as it is:
    `*Amended <date> (#502): as built, the bound is 1 MiB of text parts and file-part names and types, plus 16 KiB of header bytes for the part being read, plus Vapor's buffered chunks (high-water mark 20), plus the reader's own short-lived copies of the chunk it is handling. The reviews of PR #490 found each term.*`
    Add the two proposed notes ("Filenames": a name that is exactly `.` or `..`
    also becomes `upload`; `UploadedFile` paragraph: the two blank shapes are
    `nil`) unless the owner has said to drop them.

11. **SKILL.md (item 6c).** Line 681: "in a URL-encoded body only" becomes
    "in a URL-encoded body, or in a multipart body on an upload route". The
    bullet below it already says so.

12. **Ledger and gate.** Tick `#502` in `docs/issues/m5/README.md`. Run
    `swift format lint`, then `bin/check` through the gate script. Run the two
    multipart suites in a `swift:6.2-noble` container on its native filesystem
    (the reason item 2 exists is Linux coverage) and record the command and
    result in the PR body, with the `bin/check` result.

## Test Strategy

Swift Testing only; no goldens, no MongoDB (neither suite needs it), no
generator change.

`MultipartDecodingTests` (reader and decoder, no `Request`):

- `filenameIsNotAPath` — one row changed (`("..", "..")` → `("..", "upload")`),
  six added. The changed row is the issue's criterion, not a regression: the
  old row pinned the behaviour the review asked to remove.
- `filenameStarIsAFilePart` — new.
- `emptyDelimiterLineBeforeTheClose` — new, two endings, every split point.
- `blankCrossTypeShapesAreNil` — new; pins today's behaviour, both encodings.
- `drainFreesTheEventList` — new, with its positive control and a mutant run.

`MultipartRequestTests` (running server):

- one new parameterised test, three rows, each asserting status, empty log,
  empty spool and a following 200.

No existing test other than the one `filenameIsNotAPath` row should change. If
another does (for example an attachment test that stored a file named `..`;
none was found by `grep '"\.\."' Tests`), report it.

Linux: the container run of both suites is part of the acceptance, not a
courtesy. `CumulusCoreTests` runs on Linux.

## Non-Goals

- Refusing the two cross-type shapes, unless the owner chooses it. Do not add
  `decodeIfPresent` overloads "while here".
- Decoding `filename*=` (RFC 5987), or choosing between `filename` and
  `filename*` when both are sent. Document the one shape the issue names.
- Changing what the reader accepts for `…\r\n--x\r\n--x--`. It is pinned as
  accepted, as the issue says.
- Reducing the per-chunk copies (`completionCuts`, `count`, the merged buffer).
  The issue asks for the sentence to be true, not for the copies to go. If the
  owner wants them gone, that is a follow-up issue with a measurement.
- The part-header cap and the boot sweep of the spool directory (the issue's
  own out-of-scope list; the sweep is #437's).
- Sanitising names that do not come through `displayName`:
  `Attachment(rebuiltFrom:)` takes its filename from a rich-text element, and
  `AttachmentStore.headerFilename` would still pass `..` from a stored
  `PrivateAttachment`. Neither is in the issue.
- An unknown `Content-Disposition` parameter (`; foo=bar`) makes Vapor return
  no disposition, so the part is `unreadable`. Seen while reading the parser;
  not in the issue. Mention it in the PR body as an observation, do not fix or
  pin it here.
- Editing ADR 0069's accepted sentences, or ADR 0079/0082.
- Any change to `MultipartTestSupport.swift` beyond what a step needs (none is
  expected), or to `TestBrowser`.

## Risks

- **Early answers on Linux.** The three new rows answer while the client may
  still be sending up to 2 MB. This was observed safe on macOS; the existing
  `longPartHeaderIs400` rows do the same and passed the container run recorded
  in PR #490. If a row is flaky on Linux (the client sees a reset before the
  response), that is a finding about Vapor's handling of an unread stream:
  report it, do not add retries or shrink the bodies.
- **Whether the rows really stream.** A refused request runs no action, so
  "streamed" cannot be logged as `data=nil`. The rows rely on size (over 1 MB,
  several reads) and on `Content-Length` being under the limit. Step 8's size
  assertions guard that.
- **`filename*` contingency.** Source reading and a standalone parser run say
  "file part"; the issue says "text part". The pin test decides. Budget for the
  doc line going either way.
- **The trailing-CRLF ending in step 3** is predicted from the parser source,
  not run.
- **`capacity == 0`** was probed on macOS 6.4.4 only. If 6.2 on Linux reports a
  small non-zero capacity for `[]`, loosen to a bound far below the control
  (for example `< 16`) and say so; do not drop the positive control.
- **`displayName` has three callers now.** `store(bytes, filename: "..")` and
  `storePrivate` change with it. Intended, but it is behaviour outside the
  Forms directory.
- **Six doc sites drift.** Re-wrapping by hand is where they diverge; run the
  identity command after `swift format`.
- **Shared worktree state.** The worktree's `.build` had a lock at planning
  time and two uncommitted reviewer-memory files; stage explicit paths.

## Complexity Assessment

**medium** — agreed with the label. No single item is hard and only one line of
shipping logic changes, but there are nine items across about fifteen files,
three new running-server rows whose Linux behaviour must be proven in a
container, one owner decision, and one issue claim (`filename*`) that the
source contradicts. It would stay medium if the owner chooses "refuse".

## Amendment 1 (2026-12-16): review of PR #528

The owner said "Fix it" to the review's Should Fix and its `filename*=` doc nit (review: https://github.com/nwwatson/cumulus/pull/528#issuecomment-7794169804). Nothing else changes.

1. **The empty-spool check must prove a file was spooled.** `spoolContents` returns `[]` for a missing directory, and the directory is only created when a file part is spooled, so `#expect(spoolContents(spool).isEmpty)` also passes when nothing was ever written. In `MultipartRequestTests.droppedPartWayIsRefused`, add `#expect(FileManager.default.fileExists(atPath: spool))` beside the `isEmpty` check. In `longPartHeaderIs400`, add the same check only for rows where a file part is spooled before the refusal; if no row spools a file first, leave that test as is and say so in the report.
2. **`UploadedFile.filename`'s doc on `filename*=`.** The raw `filename*=` value is the name only when the part sends no `filename=` after it; with both, Vapor keeps whichever comes last. Reword the public doc to say so, matching the internal comment in `Reader.begin()`.
