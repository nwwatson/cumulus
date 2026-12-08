# 0038 — `SafeHTML` is refused in text-only positions

**Status:** accepted · 2026-12-08 · extends 0002 (interpolation is decided by
type), 0005 and 0021 (the markup context), 0028 decision 6 and 0036

Issue #274. Found while planning and reviewing #253.

## Pulling need (M2, recurring in M3 and M5)

The #218 admin post form (M2) put a `SafeHTML` body in a `<textarea>`.
`{ post.bodyHTML }` compiled and rendered raw, so a stored `</textarea>` ended
the box. The port is safe only because ADR 0028 decision 6 tells the author to
write `{ post.bodyHTML.value }`. ADR 0036 made the *scaffold* fail to compile
there; a hand-written template still compiles silently.

The same shape recurs:
- the M3 newsletter form (`admin/newsletters/_form`) edits a rich body;
- the M5 rich-text editor needs the body HTML in a hidden input's `value=`.

## Decision

### The developer surface

Nothing new to write. What the compiler accepts changes:

```html
<!-- app/views/components/admin/post_fields.html -->
<textarea id="bodyHTML" name="bodyHTML">
{ post.bodyHTML }</textarea>
<!-- error: SafeHTML is written raw, which could end this <textarea>, <title> or
     attribute value — write `.value` to show the markup as text -->

<textarea id="bodyHTML" name="bodyHTML">
{ post.bodyHTML.value }</textarea>                               <!-- escaped -->
<input type="hidden" name="body" value={ post.bodyHTML.value }>  <!-- escaped -->
<div class="prose">{ post.bodyHTML }</div>                       <!-- raw, as before -->
<meta name="description" content={ site.description }>           <!-- unchanged -->
```

The error is reported at the template line. ADR 0036's `#sourceLocation`
mechanism already does this for every interpolation.

### Text-only positions

A **text-only position** is any interpolation where at least one candidate
path (ADR 0005) is in one of these:

- RCDATA content: `<title>`, `<textarea>`;
- a quoted attribute value (`title="{ x }"`);
- an attribute value the compiler quotes (`value={ x }`);
- an unquoted attribute value that has begun (`href=/t/{ slug }`), where
  ADR 0005 allows one.

`MarkupContext`'s `.plain` verdict splits in two:

| Verdict | Where | Emits |
|---|---|---|
| `plain` | every path is in element text or `<noscript>` content | `buffer.text(expr)`, as today |
| `escaped` (new) | the paths that today give `plain`, when any of them is a text-only position | `buffer.escaped(expr)` |

The `.quoted` verdict (an attribute value the compiler quotes) emits
`buffer.escaped` between the quotes it writes. When paths disagree, the
stricter emission wins, as `css` does in ADR 0021.

### The runtime

`HTMLBuffer.escaped(_:)` has the same overloads as `text(_:)`: `String`,
`some CustomStringConvertible` and their optionals, all escaped. The
`SafeHTML` and `SafeHTML?` overloads are
`@available(*, unavailable, message:)`, the ADR 0021 pattern for `css`. The
message names `.value`.

`escaped` is `public` only because generated code in the app module calls it.
Its doc comment says so, as `css` does.

`SafeCSS` is `CustomStringConvertible` (ADR 0021), so `style={ css }` keeps
escaping and compiling.

### Unchanged

- **Element text:** `{ safeHTML }` stays raw. That is what `SafeHTML` is for
  (ADR 0002), so the existing goldens for element text do not move.
- **`<noscript>` content:** stays `buffer.text`. With scripting off a browser
  parses it as markup, so trusted markup is meaningful there.
- **`<style>` content:** `buffer.css`, as in ADR 0021.
- **Component props** (`<Card title={ x }>`): these are Swift arguments, not
  buffer writes.
- **Slots and `@children`** in attribute values and RCDATA are already refused
  (`CodegenError`).
- **`.txt` and XML formats:** they have their own buffers and rules (ADR 0022).
- **ADR 0036's scaffold `as String`** stays. It is now redundant for
  `SafeHTML`, but it still gives `--skip` a compile error for other type
  mismatches, which ADR 0033 promised.

## Rails analogue, and where Cumulus differs

Rails decides at runtime from the `html_safe` flag on the string:
- **Attribute values:** tag helpers escape quotes even in an `html_safe`
  value, so Rails is safe there.
- **Textareas:** `text_area` and `content_tag(:textarea, value)` write an
  `html_safe` value through unescaped, so Rails has exactly this breakout.

Cumulus has no runtime flag to consult. The compiler knows the markup context
statically (ADR 0005) and Swift's overload resolution knows the type, so the
check is a compile error, not runtime behaviour.

## Rejected

- **Escape `SafeHTML` in text-only positions instead of refusing it.** The
  output would be right, but what `SafeHTML` means would then depend
  invisibly on where it sits. That is more magic than it's worth, and it
  diverges from ADR 0021 (which refuses) and ADR 0036.
- **A `CodegenError` in the template compiler.** The compiler does not know
  Swift types. Only overload resolution can tell `SafeHTML` from `String`.
- **Documentation only** (ADR 0028 decision 6 as it stood). That is what
  #218 relied on, and it is how this gap shipped.

## Consequences

- An app that interpolates a `SafeHTML` in a text-only position stops
  compiling, with a message naming the fix. Prose has no such site: its
  `SafeHTML` uses are element text and `post_fields.html`'s `.value`. A
  prose-swift build confirms this as part of the implementation.
- The template goldens change wherever an attribute value or RCDATA
  interpolation is pinned: `buffer.text` becomes `buffer.escaped`. The
  rendered HTML does not change for any type that compiled before, except
  `SafeHTML`, which now does not compile there.
