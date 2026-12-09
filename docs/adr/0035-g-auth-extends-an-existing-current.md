# 0035 — `cumulus g auth` extends the app's `Current` instead of owning it

**Status:** accepted · 2026-12-08 · amends 0029 decision 5 (the Models row);
builds on 0033 decision 2 and 0034 decision 1

Issue #245, found porting #216 into prose-swift.

## The Prose need (M2)

`cumulus g auth` writes `app/models/Current.swift`, an `enum Current` that
holds `session` and `user`. The conventions skill teaches that same file for
any request context (`enum Current { static let site = RequestLocal<…>() }`,
ADR 0010 §4 / ADR 0029 §3). prose-swift has had one since M1 (`site`,
`navigation`, `baseURL`). So `g auth` refused to run there:

```
$ cumulus g auth
Error: these files already exist (pass --force to overwrite): app/models/Current.swift
```

`--force` would have dropped the app's three statics. The port moved the
file out of the way, ran the generator, and merged the two enums by hand
(prose-swift 7368fdc). Any app that followed the conventions before adding
auth hits this. #216 is M2's auth port, so M2 is the milestone.

## The surface

`g auth` writes two files where it wrote one:

```swift
// app/models/Current.swift — written only when the app has no Current.swift
import CumulusCore

/// What the rest of one request can read without passing it along.
/// Rails analogue: a `Current` class on `ActiveSupport::CurrentAttributes`.
///
/// Each value is a `RequestLocal`: a filter sets it and the action and its
/// page read it. Reading one that was never set traps (ADR 0029 §3). Add
/// your own beside the ones `cumulus g auth` adds in `Current+Authentication.swift`.
enum Current {}
```

```swift
// app/models/Current+Authentication.swift — always written
import CumulusCore

/// Who is signed in, for the rest of one request. Rails analogue:
/// `Current.session` and `Current.user`. …
extension Current {
    /// The signed-in session.
    static let session = RequestLocal<Session>()
    /// The signed-in user.
    static let user = RequestLocal<User>()
}
```

In prose-swift, with its own `Current.swift`:

```
$ cumulus g auth
create  app/config/auth_routes.swift
…
create  app/models/Current+Authentication.swift
skip    app/models/Current.swift
…
```

The app's `enum Current` is kept byte for byte, and `Current.session`,
`Current.user`, `Current.site` all compile, because Swift allows static
stored properties in an extension. No merge by hand.

## Decisions

### 1. The auth statics live in an extension file

`Current+Authentication.swift` holds `extension Current { session; user }`.
`Current.swift` holds only `enum Current {}` and the doc comment that says
what `Current` is for. The name follows the repo's `Type+Topic.swift`
convention, and its basename is unique under `app/`, so ADR 0034
decision 1's refusal never meets it.

The extension works whatever kind of type the app's `Current` is (enum,
struct or class), and the compiler names any clash (an app that already
declares `Current.user`) as a redeclaration, at the line.

### 2. `Current.swift` is created only when missing

A generator file can be marked *create if missing*. The writer then
classifies it:

| Target | Outcome | Under `--force` |
|---|---|---|
| absent | `create` | `create` |
| same bytes | `identical` | `identical` |
| other bytes | `skip`, **never a conflict** | `skip` |
| a `.swift` file with its basename elsewhere under `app/` | `skip`, not ADR 0034's refusal | `skip` |

The target is checked first, so a file that is both present and twinned
elsewhere is `identical` or `skip` by the rows above; neither case writes.

Only `app/models/Current.swift` is marked. `--force` does not overwrite it:
replacing the app's `Current` with an empty enum is the data loss this ADR
exists to stop, and the file holds nothing `g auth` needs. To get the
generated copy back, delete the file and run again.

An app whose `Current` is declared in a file with another name (say
`RequestContext.swift`) gets the empty `Current.swift` and a compile error,
"invalid redeclaration of 'Current'". Deleting the generated file fixes it.
This is the same answer ADR 0029 §5 gives for an app that already has
`admin` or `adminRoot`.

### 3. A kept `Current.swift` gets a printed step

When `Current.swift` comes out `skip`, the printed steps gain one:

```
In app/models/Current.swift (kept), delete any `session` or `user` your
Current already declares: Current+Authentication.swift declares them now.
```

An app that ran `g auth` before this ADR (prose-swift among them) has
`session` and `user` in its own `Current.swift`. A re-run keeps that file
and creates the extension, and the build fails with `ambiguous use of
'user'` at the first reader, naming neither file. Deleting the new file
does not help, because the next run writes it again, so the step names
the remedy. The step is printed on every `skip` of that file, since the
generator does not read Swift source to tell whether the two statics are
there.

Rails analogue: Thor's `create_file path, skip: true`. Rails' own
authentication generator writes `app/models/current.rb` with `template` and
prompts on a conflict. Its `Current` is a class with `attribute :session`,
so a Rails app with its own `Current` has the same merge by hand.

## Where Cumulus diverges, and why

Ruby could reopen `class Current` anywhere at runtime. Swift can too, but
only for methods and *static* stored properties, and a type must be declared
exactly once per module. So the declaration and the auth statics go in
separate files, and the declaration is the one file a generator may leave
alone.

## Rejected

- **A flag (`--skip-current`, or `--skip` for one path).** It works only
  once the user has seen the refusal, and still leaves them to add
  `session` and `user` by hand. `--skip` already exists and keeps every
  conflicting file, which is not what is wanted on a re-run.
- **Printing a merge step on conflict.** It is the manual merge of #216,
  written down. The generator can avoid it entirely.
- **Parsing the app's `Current.swift` and inserting the two statics.** Swift
  source has no safe place to insert lines (ADR 0029 §5). More magic than
  it's worth.
- **Naming the generated declaration `AuthCurrent` or putting the statics on
  `User`.** Every app would read `Current.user` differently from Rails and
  from the conventions skill.

## What changes

- `Sources/cumulus/AuthTemplate/app/models/`: `Current.swift` reduced to the
  declaration; `Current+Authentication.swift` added.
- `GeneratedFile` gains `createIfMissing` (default `false`);
  `GeneratedFileWriter.write` classifies such a file as above.
  `AuthGenerator` marks `app/models/Current.swift`, and its printed steps
  add decision 3's step when that file is `skip`.
- Tests: the file list, an app with its own `Current.swift` (kept, no
  refusal, the extension written), the same under `--force`, and the
  generated-app build.
- The conventions skill's `g auth` file list names the new file.

No new dependency.
