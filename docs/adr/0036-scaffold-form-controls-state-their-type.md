# 0036 — Scaffold form controls state their type

**Status:** accepted · 2026-12-08 · extends 0033 (the type table; the
fields-component sample; the `--skip` verdict) and 0028 (decision 6)

Issue #253. `g scaffold --skip` over a model whose `text` field is `SafeHTML`
(found in #218, the admin posts port) generated a fields component that
compiled and rendered the markup raw.

## Decision

The `string` and `text` controls in the fields component state the type the
spec gave them, with a Swift coercion:

| Spec | ADR 0033 | Now |
|---|---|---|
| `body:text` | `{ post.body }</textarea>` | `{ post.body as String }</textarea>` |
| `notes:text?` | `{ post.notes }</textarea>` | `{ post.notes as String? }</textarea>` |
| `title:string` | `value={ post.title }` | `value={ post.title as String }` |
| `subtitle:string?` | `value={ post.subtitle }` | `value={ post.subtitle as String? }` |

## Why

`HTMLBuffer.text` has a `SafeHTML` overload that writes the value raw (ADR
0002: the type decides). So `{ post.body }` compiled against a `SafeHTML`
field, and a stored `</textarea>` ended the box (ADR 0028 decision 6). A
quoted attribute value compiles to the same `buffer.text(...)`, and sanitized
markup is full of `"`, so the `string` input had the same breakout. ADR 0033
promised "a compile error at each place the existing model differs"; this was
the one place nothing failed. The rendered HTML for a `String` field is
unchanged.

## What the developer sees

```text
components.admin.memo_fields.html:7:26: error: cannot convert value of type 'SafeHTML' to type 'String' in coercion
    buffer.text(memo.body as String)
```

The location is the template's own line (the generated file's
`#sourceLocation`); the field is named in the snippet swiftc prints, not in
the message. The fix is the one ADR 0028 decision 6 names: write
`{ post.bodyHTML.value }` in the fields component.

## Unchanged

The item component (show and index pages) still writes `{ post.body }`:
element text, where raw output is what `SafeHTML` means. The `int` and
`double` inputs are unchanged; any other mismatched type is escaped, and
`datetime`, `references` and `bool` already fail to compile against `SafeHTML`.

## Rejected

- A `String`-only helper function: new API for one generator.
- Escaping `SafeHTML` inside textareas in the template compiler: changes
  ADR 0002's rule that the type decides.
