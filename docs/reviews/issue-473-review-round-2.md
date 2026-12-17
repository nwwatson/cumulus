# Review, round 2: issue #473, ActivityPub port (fixes and rebase)

Reviewed 2026-12-17. prose-swift `issue-473-activitypub` at `b25c24e` over
`master` `6cb459b` (phase commits `3b547da`, `402a03d`, `b25c24e`), compared
with the first round's `33391ce`/`48c1201`/`356148b` by
`git range-diff dde9105..356148b 6cb459b..b25c24e`. Prose (Ruby) read at
`c176ff7`.

**Verdict: no Blocking finding.** Every first-round finding is fixed except
the ledger line, which cannot be finished until the phase B and C PRs
exist. The fixes and the rebase onto #450 introduced no defect I could
find. Three nits.

Paths are relative to
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-473` unless they
start with `docs/`.

## First-round findings

| # | Finding | Status | Evidence |
|---|---|---|---|
| Blocking 1 | `JSONValue.parse`: seconds of CPU on Linux, a crash on macOS | Fixed | `app/helpers/JSONValue.swift:53-58` and `:104-300`: one pass over the bytes, `Encodable` only (`:19`), depth checked on entry to both `array` (`:146`) and `object` (`:169`). Probe results below. Rows: `Tests/AppTests/JSONValueTests.swift` (depth 100/101, 300/512/100,000 arrays, 256 KB deep-then-wide), `InboxSecurityTests.swift:58-79`, `ActorFetcherTests.swift:154` |
| Should fix 2 | A cached key id could shadow another actor's key | Fixed | `app/services/activitypub/ActorFetcher.swift:82-86,101-103`; `ActorFetcherTests.swift:126` (other host, another user on the same host, a name that only shares a prefix) and `:145` (path form kept). Bypass analysis below |
| Should fix 3 | Three inbox rows passed with their check removed | Fixed | `InboxSecurityTests.swift:195` (actor is Mallory, key published as `#other-key`: only `ActorFetcher.swift:64` refuses), `:213` (signed by the 1024-bit private key the document publishes: only the floor refuses), `:323` (a valid, correctly signed actor padded past 1 MiB: only the cap refuses). The redirect half says in its comment that it does not discriminate and names what does |
| Should fix 4 | No test that a form POST with an ActivityPub `Accept` is refused | Fixed | `ActivityPubDiscoveryTests.swift:171`, for the comment and the love routes, federation on (`:23-28`). 422 can only be the token check: both routes sit behind `RequireIdentity`, which would answer otherwise |
| Nit | Site key decrypted for every inbox request | Fixed | `app/controllers/activitypub/InboxesController.swift:35-43`; pinned by `InboxSecurityTests.swift:351` (a stored key that is not a key, stale date: 401, where the old order would be 500) |
| Nit | `publicKeyPem` omitted instead of `null` | Fixed | `app/services/activitypub/ActivityPubDocuments.swift:40-52`; `ActivityPubDocumentsTests.swift:98` |
| Nit | Filter applied to the whole HTML group | Fixed, with a stated remainder | `app/config/routes.swift:70-77`: the `posts` resource only. `/posts` (index) shares it because `Resources` registers both; the filter's doc comment says so (`app/filters/StartFormTokenUnlessActivityPub.swift:16-23`). `ActivityPubDiscoveryTests.swift:159` pins that `/` gets the cookie again |
| Nit | Settings copy promised delivery | Fixed | `app/views/admin/settings/edit.html:230` |
| Nit | Ledger names only PR #61 | Not fixed yet (cannot be) | `docs/issues/m5/README.md:505` still reads "phase A of three; B and C follow". `gh pr list` shows only prose-swift#61. Add the numbers when the B and C PRs are opened |

Linux crash (plan A1): `app/controllers/PostsController.swift:89-97`, six
sequential awaits with the reason in a comment. All reads still precede
`PostView.record` (`:120`), so "a read that throws records nothing" holds.

## Blocking

None.

## Should fix

None.

## Nits

- `InboxSecurityTests.swift:75` and `ActorFetcherTests.swift:154` put a
  one-second bound around a whole request (Mongo, the rate-limit write, a
  local HTTP fetch), not around the parse. They passed in three gates and on
  Linux, but a loaded gate could tip them. The parse-only bound is already
  in `JSONValueTests`; these two would discriminate as well with 5 s (the
  old parser took 8.6 s on Linux and minutes on macOS).
- `app/helpers/JSONValue.swift:25,184`: object keys are Swift `String`s, so
  two keys that are canonically equivalent are one key (`"K"`, the
  Kelvin sign, and `"K"`: the later one wins). Ruby keeps both. The old
  `JSONDecoder` path did the same, and no key the port reads can be reached
  this way from another actor's document, so nothing follows from it. Worth
  a clause in the doc comment beside "a repeated object key keeps its last
  value".
- `ActorFetcher.swift:98-100` names GoToSocial's `<id>/main-key`, but
  `forKeyID` (`:62`) still finds the actor by cutting the key id at `#`, so
  an uncached path-style key is fetched at the key's own URL and refused as
  an id mismatch. Inherited from Prose (`actor_fetcher.rb`), not introduced
  here; the comment reads as if such keys work end to end.

## `JSONValue` parser

Read in full, then probed standalone (the branch's `JSONValue.swift` plus a
driver in the scratchpad, run inside a detached task so the stack is a
concurrency thread's, as in the handler). No crash in any build.

| Body | Size | macOS `-O` | macOS debug | `swift:6.2-noble` `-O` | noble debug |
|---|---|---|---|---|---|
| 500 nested arrays | 1 KB | 0.05 ms, refused | 0.08 ms | refused | 0.25 ms |
| deep (500) then wide | 256 KB | 2 ms, refused | 2 ms | 3 ms | 3 ms |
| deep (99) then wide | 256 KB | 3 ms, parsed | 33 ms | 5 ms | 19 ms |
| deep (99) then wide | 1 MiB | 25 ms | 113 ms | 21 ms | 74 ms |
| 1,000,000 `[` | 1 MB | 16 ms, refused | 12 ms | 11 ms | 9 ms |
| 90,000 distinct keys | 1 MB | 130 ms | 290 ms | 42 ms | 128 ms |
| 170,000 `é` | 1 MB | 16 ms | 402 ms | 13 ms | 54 ms |
| 87,000 surrogate pairs | 1 MB | 94 ms | 342 ms | 8 ms | 47 ms |
| 170,000 numbers | 1 MB | 81 ms | 356 ms | 20 ms | 160 ms |

Nothing is quadratic: the worst 1 MiB body costs 0.4 s in a macOS debug
build and 0.13 s optimised.

Correctness:

- Depth: `value(depth: 0)` enters a container at `depth + 1` and refuses
  over 100, for arrays, objects and any mix. 100 levels parse, 101 do not;
  recursion never passes 100 frames of `value`/`array`/`object`.
- Escapes: the eight short escapes, `\uXXXX` in either case, surrogate
  pairs joined; a lone high or low surrogate, a high one followed by a
  non-surrogate, a short or non-hex `\u`, an unknown escape and a raw
  control byte are refused. `\u0000` is accepted.
- UTF-8: each string is validated (`String(validating:as:)`); overlong
  forms, encoded surrogates, a value past U+10FFFF and a truncated sequence
  are refused. A BOM and a NUL outside a string are refused.
- Numbers: the RFC grammar is checked before `Double` reads the text
  (`01`, `1.`, `.5`, `+1`, `-`, `1e`, `0x10` refused); a value that
  overflows `Double` is refused, as the doc comment says.
- Whole input: trailing bytes after the value are refused; a `Data` slice
  with a non-zero start index parses.
- Differential run: 1.5 million mutated documents against
  `JSONSerialization` on macOS, 300,000 on Linux. Every disagreement is the
  hand parser refusing what Foundation lets through: invalid UTF-8, a
  trailing comma (macOS), a NUL byte (Linux) and overflowing numbers. It
  never accepted a document Foundation refused.

One oddity, of no consequence: on macOS, `Double` returns `nil` for a
number of a million digits, so such a number is refused there and read on
Linux.

Callers: `InboxesController.swift:23`, `ActivityPubClient.swift:52` (the
only way `ActorFetcher` reads a document), and the tests and goldens
(`ActivityPubTestDatabase.swift` `load`, `ActivityPubDocumentsTests`).
`grep` finds no `JSONDecoder` or `JSONSerialization` left on any ActivityPub
path.

## Key-id binding

`isKeyID(_:under:)` accepts the actor id itself, `<id>#…` and `<id>/…`.
A document is stored only after its `id` equals the URI that was fetched
(`ActorFetcher.swift:32`), so to shadow a victim's key an attacker needs an
actor id that it serves and that is a prefix of the victim's key id ending
just before a `#` or a `/`. For `https://victim.example/users/v#main-key`
those prefixes are `https:`, `https:/`, `https://victim.example`,
`https://victim.example/users` and `https://victim.example/users/v`. The
first two are not fetchable URLs and the rest resolve to the victim's host.

- Query string, port, userinfo: the comparison is on the whole string, so
  none of them can make an id on one host a prefix of a key id on another.
- Trailing slash on the id (`https://h/users/x/`, as Threads uses) accepts
  `…/x/#main-key`: its own key.
- Case and percent-encoding: no normalisation is done, so a differently
  spelled key id is simply a different, unmatched string. That can only
  refuse, never shadow.
- Same host: an actor at `https://h/a` can claim a key id under
  `https://h/a/…`. Both belong to one server, which can already publish
  anything for its users.
- Swift compares strings by canonical equivalence, so an id spelled with
  the Kelvin sign equals one spelled with `K`. The stored key id must still
  match the victim's byte for byte in Mongo, and the host such an id
  resolves to is still the victim's. No bypass found.

## Rebase onto #450

- `PostsController.show` keeps `ProseAttachments.load` and passes
  `attachments` to `PostsShow` (`:102-103,127`); the diff against
  `6cb459b` is only the ActivityPub branch, the sequential awaits and the
  `PostsShowResponse.page` wrapper.
- Article attachment: `ActivityPubDocuments.swift` builds it from
  `post.featuredImage` (`contentType.rawValue`, `url`). Ruby
  (`article_serializer.rb:70-74`) writes `type`, `mediaType` from
  `featured_image.content_type`, `url` from `Urls.blob_url`, `name` from the
  title. Same four members; the extension-guessing helper and its TODO are
  gone.
- `article_public.json` and `outbox.json` change in one hunk each: the
  attachment `url` becomes
  `http://prose.test/uploads/fedcba9876543210fedcba9876543210/original.jpg`.
  That is the divergence the fixtures README states (the upload URL shape).
  No other golden hunk changed.
- `Post+Destroy.swift` keeps the fediverse-like sweep beside #450's image
  purge; the test calls `destroy(on:purging:)`.

## Conventions

- Swift Testing only; no XCTest.
- No `@unchecked Sendable`, no `nonisolated(unsafe)`.
- `swift format lint` over every added or changed Swift file: clean.
- New API carries `///` with the Rails analogue or the stated difference.
- `try!` twice, both in test support, as before.

## Tests run

`swift test --filter 'JSONValueTests|InboxSecurityTests|ActorFetcherTests|ActivityPubDiscoveryTests|ActivityPubDocumentsTests|PostsControllerTests'`
on macOS against the Mongo on port 27046: 84 tests in 6 suites passed.

## Not verified

- `bin/check` at each phase tip and the full Linux run: taken as given.
- No mutant was run against the fixed inbox rows; that they discriminate
  is from reading the test and the code path it leaves as the only refusal.
- Phases A and B were not built on their own; I read the range-diff and
  the branch tip.
- The parser was probed standalone, not through the route; the route rows
  in `InboxSecurityTests` ran and passed.
- The Mastodon manual check remains pending until #477, by owner decision.
