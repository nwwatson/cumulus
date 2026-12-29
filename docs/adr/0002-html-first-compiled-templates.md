# 0002 — HTML-first templates compiled to Swift

**Status:** accepted · 2026-09-02

Views are .html files compiled to Swift by a SwiftPM build-tool plugin
(Templ/HEEx model) — not a Swift-first DSL (Elementary-style rejected: Nick
wants to write HTML, not Swift that emits HTML) and not runtime templating
(Leaf rejected: stringly-typed, runtime failures).

**The locked syntax.** `@template(name: Type, …)` header declares typed props;
`{ expr }` interpolates with HTML escaping always on; control flow is literal
Swift (`@if let …`, `@for … in …`) passed through to the compiler's output so
Swift itself type-checks it; components are templates invoked as capitalized
tags with typed attributes (`<CommentRow comment={ c } depth={ 0 } />`);
layouts are declared via `@layout(…)`; forms bind KeyPaths
(`<TextField field={ \.title } />`). Raw output exists only through the
SafeHTML type — templates have no raw() — which is the XSS policy. Generated
code carries #sourceLocation so errors point at template lines.

**Consequences.** The compiler (lexer → parser → codegen → plugin) is the
largest single piece of infrastructure and is M0, gated by golden-file tests.
Literal `{`/`}` in HTML text must be escaped as `\{`/`\}`. Editors keep
treating views as HTML (Tailwind IntelliSense, Emmet, clean diffs).

**Amended 2026-12-28.** An `else` written without its `@` straight after an
`@if` or `@else` block (`} else {`, `} else if x {`) is a compile error that
names the missing `@`. It used to be text followed by an interpolation, so the
arm's markup reached swiftc as Swift. Text that really says "else" there,
before a `{ … }`, is written `{ "else" }`.
