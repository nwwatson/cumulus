# 0105 — A scaffold's required number and date inputs say `required`

**Status:** accepted · 2026-12-26 · amends 0033 (the field spec table);
confirms 0027 decision 3

Issue #656.

## Pulling need (M6)

Clearing a number in a scaffolded form and submitting it answered a bare
"400 Bad Request" page. The visitor lost what they had typed and was not told
which field was wrong. A blank text field comes back as a 422 with the form
and a message.

## Decision

The scaffold writes `required` on the control of every non-optional `int`,
`double` and `datetime` field:

```html
<input id="stock" type="number" step="1" name="stock" value={ product.stock } required>
```

The browser points at the empty field and does not send the form, so nothing
typed is lost. It also refuses text it cannot read as a number or a date. The
sign-in and setup forms from `g auth` already work this way.

An optional field (`stock:int?`) has no `required`: a blank one is `nil`.

**The server is unchanged.** A request that skips the browser's check still
gets the 400 of ADR 0027 decision 3: a value that cannot be read as its type
never reaches the model.

`string` and `text` fields do not gain `required`. A blank one can be read,
so `.presence` reports it with the form's other messages.

## Rails analogue and the divergence

Rails casts a blank number to `nil` and lets `validates :stock,
presence: true` report it. In Swift the field is an `Int`, which has no blank
to hold, so the browser is asked first.

## Rejected

- **A `FormInput<Int>` that carries unreadable text to a 422.** It answers
  every client the same way, but it is a new framework type, a new argument
  on `create` and `save`, and more code in every scaffold with a number. It
  can be added when an app needs it.
- **Making the Draft's field optional.** `apply` would then have to invent a
  value or fail, in every generated model.

## Consequences

- `ScaffoldEmitter` and the scaffold goldens. No framework change.
- #656 asked for a 422 for a blank or non-numeric value. The owner chose the
  browser's check instead, and the issue's criteria say so.
