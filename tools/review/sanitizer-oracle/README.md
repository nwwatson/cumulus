# html5lib oracle for HTMLSanitizer (#16)

A **review-time** tool, like `tools/review/html5-oracle/`. It is not a test
target and not part of `bin/check`; nothing under `Sources/`, `Tests/` or
`Plugins/` depends on it.

ADR 0031 claims that the sanitizer's canonical output grammar is read the
same way by every HTML5 parser, so a browser builds only what the allowlist
permits. The Swift tests check that claim with the sanitizer's own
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

## Running it

```sh
# once (needs network for pip)
python3 -m venv .build/oracle-venv
.build/oracle-venv/bin/pip install html5lib==1.1

# every run
CUMULUS_SANITIZER_ORACLE_OUT=$PWD/.build/sanitizer-oracle \
  swift test --filter "SanitizerPropertyTests/oracleDump"
.build/oracle-venv/bin/python3 -I tools/review/sanitizer-oracle/oracle.py \
  .build/sanitizer-oracle/sanitizer.jsonl
```

`oracleDump` writes one JSON line per corpus entry and per generated input
(the same 20,000 the property test uses), each with the YouTube embed's
output. Without `CUMULUS_SANITIZER_ORACLE_OUT` it does nothing, so
`bin/check` never writes the file.

The last line printed is the result:
`parsed=N outputs-with-findings=M`. `M` must be 0. Any finding is a
sanitizer bug: add the input to `Tests/CumulusViewTests/Sanitizer/Fixtures/corpus/regressions.jsonl`
and fix the sanitizer.

## Baseline

`baseline.txt` records the run at the commit that added the tool. To check
that the script can find something, feed it a hand-written line such as
`{"input":"","output":"<a href=\" java&#9;script:x\">x</a>"}`: it reports
`href scheme 'javascript' on <a>`.
