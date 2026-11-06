# Fixtures for testing the harness itself

Several of these are **deliberately wrong** — they exist to prove the
comparison, the diff, and each failure message actually fire. They are kept
out of `../Goldens/` so the real corpus stays all-passing.

| Fixture | Proves |
|---|---|
| `passing` | a correct fixture reports no failures |
| `mismatched-tokens` | a changed token stream fails, with a readable diff |
| `pinned-diagnostics` | the diagnostics fixture kind passes when pinned, in the rendered `file:line:col:` format (#8) |
| `unpinned-diagnostics` | input that fails to compile with nothing pinned is a failure |
| `unexpected-success` | pinned diagnostics that no longer fire is a failure |
| `unavailable-stage` | pinning a stage the compiler cannot run is a failure |
| `no-expectations` | a fixture pinning nothing at all is a failure |
| `pending` | a `PENDING` fixture pinning nothing passes, and update mode leaves it alone |
| `stale-pending` | a `PENDING` marker alongside a real expectation is a failure |
| `companion` | a companion template beside `input.html` (`part.html`) is discovered as its own fixture, `companion/part`, and checked against `part.expected.*`; one a directory down (`layouts/wrapper.html`) is `companion/layouts/wrapper`, checked against `layouts/wrapper.expected.*` and compiled by its view path, so it emits `extension Layouts {` (#47) |
| `unexpected-warning` | a fixture that compiles but warns (`children: Slot` never rendered) with no `expected.diagnostics` checked in is a failure — a warning is a diagnostic like any other |
| `pinned-warning` | the same input passes once its `warning:` diagnostic is pinned in `expected.diagnostics` (#8), and update mode still blesses every stage beside it |
| `rejected-at-codegen` | update mode on a fixture the compiler rejects writes expected.diagnostics and nothing else, even though the lexer and parser accept the input (#36); check mode refuses a stale `expected.tokens`/`expected.ast` copied beside it, matching or drifted (#68) |
| `rejected-at-parser` | a lexer-clean input the parser rejects (dangling `@else`); `expected.tokens` copied beside it is refused by check mode even though the lexer could still describe the input (#68) |
| `text-primary` | a non-HTML primary (`input.txt`) is discovered (#173, ADR 0012): it compiles under the view path `text-primary.txt`, so it is lexed in text mode (`<Name>` is text) with the header's line break trimmed, its pragmas and diagnostics carry `text-primary.txt`, and it emits a `TextTemplate`. Expectations are hand-written, never blessed. A directory holding two primaries is a failure — proved on a scratch copy of `passing`, not a fixture |
