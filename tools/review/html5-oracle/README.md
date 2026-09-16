# html5lib oracle for the markup scanner (#5)

A **review-time** tool. It is not a test target, not a CI step, and not a
`Package.swift` dependency — nothing under `Sources/`, `Tests/` or `Plugins/`
refers to it, and `swift format lint` never sees it. It exists because the
scanner's own unit tests have never found a hole in `MarkupContext` and this
tool has found every one of them (review passes 3 and 4 of PR #40).

What it does: `Probes.swift` compiles templates through the real
`Lexer → Parser → TemplateCodegen`, interprets the emitted Swift with random
arm choices and 0–3 loop iterations, substitutes hostile payloads for every
interpolation, and writes the rendered HTML as JSON lines. `oracle.py` parses
each line with html5lib (a spec-compliant HTML5 parser) and reports any
attribute named `onxx*`/`onyy*` or element named `zz*`/`yy*` — either means
an escaped runtime `String` reached attribute-name or element-name position
in a browser.

The payload alphabet matters. Pass 3 used only `zz onxx=1`, which contains
no `-`, `!` or `]`, so it could not show that a string can *complete* a
comment or CDATA closer together with the literal text after it
(`<!-- { x }>` with `x = "--"`). Pass 4 added those characters and closer
fragments (`ipt`, `le`, `/`); if you add a scanner state, add the fragments
and payloads that reach it.

## Running it

```sh
# once
python3 -m venv .build/oracle-venv
.build/oracle-venv/bin/pip install html5lib==1.1

# every run — the copy must not outlive the run
cp tools/review/html5-oracle/Probes.swift Tests/CumulusTemplatesTests/ZZOracleProbes.swift
CUMULUS_ORACLE_OUT=$PWD/.build/oracle swift test --filter ZZOracleProbes
rm Tests/CumulusTemplatesTests/ZZOracleProbes.swift
git status --porcelain   # must not list anything under Tests/

.build/oracle-venv/bin/python3 tools/review/html5-oracle/oracle.py .build/oracle/repro.jsonl
.build/oracle-venv/bin/python3 tools/review/html5-oracle/oracle.py .build/oracle/fuzz.jsonl
```

Outputs in `$CUMULUS_ORACLE_OUT`: `repro-report.txt` (every reproduction,
compiled body, rendered output per `x` value, scanner state per
interpolation), `realistic-report.txt` (templates that must compile, and
templates that must be refused), `fuzz-report.txt` (compile/refusal counts
and scanner-as-oracle hits), plus `repro.jsonl` / `fuzz.jsonl` for
`oracle.py`. The last line of each `oracle.py` run is the number that
matters: `rendered-html-with-injection=N distinct-templates=M`.

## Baselines

`pass-3-baseline/` — the reviewer's pass-3 outputs at `e905c0d` with the
pass-3 harness (payload `zz onxx=1` only): 115 distinct injecting templates
on the fuzz.

`pass-4-baseline/` — the **extended** harness run against the same commit,
`e905c0d`, before Amendment 4 was built. Fuzz: `parsed=26888
rendered-html-with-injection=97 distinct-templates=66`; reproductions:
`parsed=715 rendered-html-with-injection=331 distinct-templates=31`,
including `p4-1`, `p4-2`, `p4-3` (a payload completing a comment closer)
and `p4-7`–`p4-11` (a payload completing a raw-text closer; an exact-exit
lure). `realistic-report.txt` shows five `UNEXPECTEDLY COMPILED` lines —
the shapes Amendment 4 refuses that the baseline still accepts.

The bar after Amendment 4 is `rendered-html-with-injection=0
distinct-templates=0` on both files, `scanner-oracle hits: 0`, and a
realistic report with no `REFUSED:` and no `UNEXPECTEDLY COMPILED:` line.

### After Amendment 4 (built on `d0509db`; run before commit)

```
repro:  parsed=234   rendered-html-with-injection=0 distinct-templates=0
fuzz:   parsed=11014 rendered-html-with-injection=0 distinct-templates=0
fuzz-report: total=40000 compiled=3580 lexOrParse=0
             refused=[ambiguous 9407, comment 6104, script 4623, elementName 906,
                      textElement 609, insideTag 456, partial 209]
             executions=14320 jsonLines=11014  scanner-oracle hits: 0
realistic:   0 × UNEXPECTEDLY COMPILED, 0 × REFUSED (22 OK, 12 refused as expected)
```

Two edits to `Probes.swift` belong to the *after* run, not the baseline:
`isSafe` switches from `MarkupContext.State` to `MarkupContext.verdict`
(`.plain` / `.quoted` are safe; `.comment` is no longer a safe position),
and `refusalKey` gains the Amendment 4 `CodegenError` cases so the fuzz
report counts them by name instead of under `other:`.
