# 0045 — File delivery names, encoding and the outbox's reading rules

**Status:** accepted · 2026-12-09 · extends 0042 (mail), decisions 7 and 8

Issue #298 (PR #326). The #326 review found that ADR 0042 leaves six
behaviours open, and that one of them cannot be built as written. This record
settles all six. It adds no Swift API: every name an app or test writes is
already in 0042.

## Pulling need (M3)

The Prose port's magic-link flow has two readers of sent mail:

- a developer reading `tmp/mail` without a SendGrid account;
- a test following the link with `TestBrowser` (#307).

Prose's subscription form puts an address a stranger typed into `To:`. ADR
0043 refuses control characters in that address, but nothing else.

## The surface

Nothing new. For reference, what #298 builds from 0042:

```swift
app.cumulus.mail.delivery = .file(directory: "tmp/mail")   // generated configure.swift, development

let outbox = app.cumulus.mail.recording()                  // a test
let sent = try #require(outbox.last(to: "a@example.com"))
try await browser.get(try #require(sent.linkPaths.first { $0.hasPrefix("/subscriber_session") }))
```

## Decisions

### 1. The file name is the timestamp, a sanitised recipient, and a suffix on collision

0042 names the file `<UTC timestamp>-<recipient>.eml`. Taken literally, that
name has two faults:

- **Two mails to one recipient in one millisecond collide.** That happens
  with a concurrent test or a newsletter batch.
- **The recipient is stranger-typed.** An address with `/` or `../` would
  become a path.

The name keeps only ASCII letters, digits and `. _ - + @` of the address;
every other scalar becomes `_`, and the result is cut to 64 characters. The
name starts with the timestamp, so no component can be `..`.

The file is made with an exclusive create (`.withoutOverwriting`, probed on
macOS and on Linux 6.2). On a collision the next name gets `-2`, `-3`, … up
to `-1000`. After that, `.notWritten` names the last path tried. A counter in
memory was rejected because it would not separate two processes.

### 2. The timestamp is `yyyyMMdd'T'HHmmss.SSS'Z'`

It is in UTC, and it is built from whole milliseconds, not with
`DateFormatter`, which is not `Sendable` and depends on the locale. Names
sort in delivery order and contain no `:`, which Finder and Windows refuse.

### 3. Bodies are written `8bit`

Quoted-printable would turn `?token=abc` into `?token=3Dabc`. The file exists
so that someone can copy a link out of it, so that encoding would defeat it.
Line endings are CRLF, the text part comes before the HTML part (RFC 2046
§5.1.4), and non-ASCII header words use RFC 2047 encoding. The file is read,
never relayed, so 8bit's SMTP line-length limit does not apply.

### 4. `linkPaths` reads quoted `href`s on the base URL's origin

The rule is a scan, not an HTML parser. It reads `href="…"` and `href='…'`
attributes that follow whitespace. It does not read `HREF=`, `data-href` or
unquoted values; the template compiler writes none of these.

For each value it reads:

1. Character references are decoded, as `TestBrowser` decodes them.
2. A `#fragment` is dropped.
3. The value is kept only when it is the origin itself, or the origin
   followed by `/` or `?`.

The third step means `http://localhost:8080.evil.example/x` and
`http://localhost:80801/x` are not links. The origin comes from
`app.cumulus.baseURL` when the mail is delivered, not when `recording()` is
called. The text part is not read; 0042 decision 8 names the HTML part only.

### 5. `last(to:)` matches the address exactly

The comparison is string equality on `mail.to.address`, so a different-case
address does not match. A test spells the address it posted.

### 6. A second `recording()` replaces the first outbox

The first outbox stops receiving mail. There is one outbox per application,
as 0042 decision 8 says, and the newest one wins.

## Rails analogue and the divergence

`delivery_method :file` writes one mbox-style file per recipient, named by
the address and with no sanitising. Rails' `deliveries` is a global array
that its tests clear between runs. Cumulus diverges:

- one `.eml` file per mail, which a mail client opens;
- a name that is safe to build from a stranger's address;
- an outbox value per application instead of a global array.

## Consequences

- #298's acceptance criterion "two messages in the same millisecond get two
  files" is met by decision 1.
- The generated `.dockerignore` excludes `tmp/`. Development mail holds sign-in
  links, and `COPY . .` would otherwise put it in the build stage's cache.
- #303 (`cumulus g mailer`) and #307 (the subscriber port) use
  `linkPaths` as described in decision 4.
