# html5lib oracle for HTMLSanitizer (#16, #409)

A **review-time** tool, like `tools/review/html5-oracle/`. It is not a test
target and not part of `bin/check`; nothing under `Sources/`, `Tests/` or
`Plugins/` depends on it.

ADR 0031 claims that the sanitizer's canonical output grammar is read the
same way by every HTML5 parser, so a browser builds only what the allowlist
permits. ADR 0065 extends the claim to `HTMLSanitizer.comment`. The Swift tests check that claim with the sanitizer's own
tokenizer and with `CanonicalGrammarChecker`. This tool checks it with a
parser that shares no code with either: html5lib, which follows the HTML
Standard's tree construction.

`oracle.py` parses each output as a fragment inside `<div>` (how a page
embeds a post body) and reports any element outside the allowlist, any
SVG or MathML element, any attribute outside the per-element list, any
comment, any `href`/`cite`/`img src` whose scheme (as the URL Standard
reads it) is not allowed, any heading `id` outside decision 3's pattern,
and any `iframe src` that is not the YouTube embed. The allowlist is
written out again in the script on purpose.

`--preset comment` checks `HTMLSanitizer.comment` against ADR 0065's grammar
instead: it reports any element outside the 15 (`p strong em a code pre ul
ol li blockquote br h1 h2 h3 del`), any attribute outside `title` (any kept
element) and `href` (on `a`), `rel` or `target` on anything but an `a`, any
`a` without exactly `rel="nofollow noopener" target="_blank"`, any `href`
scheme outside `http https mailto tel`, any comment, and any SVG or MathML
element. The last line before the result is `links-checked=N`, the number of
`a` elements checked; a figure near zero would mean the check is vacuous.

## Running it

```sh
# once (needs network for pip)
python3 -m venv .build/oracle-venv
.build/oracle-venv/bin/pip install html5lib==1.1

# every run: one dump, then one oracle.py command per preset
CUMULUS_SANITIZER_ORACLE_OUT=$PWD/.build/sanitizer-oracle \
  swift test --filter "SanitizerPropertyTests/oracleDump"

# rich-text preset (the default)
.build/oracle-venv/bin/python3 -I tools/review/sanitizer-oracle/oracle.py \
  .build/sanitizer-oracle/sanitizer.jsonl

# comment preset
.build/oracle-venv/bin/python3 -I tools/review/sanitizer-oracle/oracle.py \
  --preset comment .build/sanitizer-oracle/sanitizer-comment.jsonl
```

`oracleDump` writes two files. `sanitizer.jsonl` has one JSON line per
corpus entry and per generated input (the same 20,000 the property test
uses), each with the YouTube embed's output. `sanitizer-comment.jsonl` has
`HTMLSanitizer.comment`'s output for the 42 comment corpus entries, the 624
main corpus entries, and the two 20,000-input generated sequences the
`generatedComment` property test uses. Without `CUMULUS_SANITIZER_ORACLE_OUT`
it does nothing, so `bin/check` never writes either file.

The last line printed is the result:
`parsed=N outputs-with-findings=M`. `M` must be 0. Any finding is a
sanitizer bug. For the rich-text preset, add the input to
`Tests/CumulusViewTests/Sanitizer/Fixtures/corpus/regressions.jsonl` and fix
the sanitizer. For the comment preset, file an issue; the fix adds the input
to `Tests/CumulusViewTests/Sanitizer/Fixtures/corpus/comment.jsonl`.

## Baseline

`baseline.txt` records the rich-text run at the commit that added the tool;
`baseline-comment.txt` records the comment-preset run. To check that the
script can find something, feed it a hand-written line. For the rich-text
preset, `{"input":"","output":"<a href=\" java&#9;script:x\">x</a>"}`
reports `href scheme 'javascript' on <a>`. For the comment preset,
`{"input":"","output":"<a href=\"/x\">x</a>"}` with `--preset comment`
reports `rel None on <a>` and `target None on <a>`.
