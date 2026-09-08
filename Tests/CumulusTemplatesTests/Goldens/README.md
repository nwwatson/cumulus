# Golden fixtures for the template compiler

One directory per case. `input.html` (and any companion templates it needs)
are the compiler's input; the expected generated Swift and rendered HTML land
beside them when the harness arrives (#9).

Fixtures committed input-only are agreed inputs for work not yet started —
they pin the syntax so the implementing issue cannot drift from its ADR.

| Fixture | Input files | Pinned by | Implemented by |
|---|---|---|---|
| `layout-basic` | `layout.html`, `input.html` | ADR 0004 | #6 |
| `component-children` | `card.html`, `input.html` | ADR 0004 | #7 |
