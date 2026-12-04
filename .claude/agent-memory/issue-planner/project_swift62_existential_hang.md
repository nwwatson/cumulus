---
name: cumulus-swift62-existential-hang
description: Swift 6.2.4 (the swift:6.2-noble deploy/CI toolchain) hangs forever, with no diagnostic, compiling an action that returns `some AsyncResponseEncodable` over a private type in the same file (any module type in release; #194) when the route parameter is typed `-> any AsyncResponseEncodable`; macOS 6.4.2 compiles it. Read before planning any change to a route-value initializer (Root/Get/Resources/Resource), any some→any signature switch, or any test file with private templates and controllers — plus Linux confirmations for the #208 form decoder and two container traps
metadata:
  type: project
---

Probed 2026-12-04 while planning #208 (scratch copy of fc1cb5e, `swift:6.2-noble`
= 6.2.4 on its own filesystem, and Swift 6.4.2 macOS).

- **The hang.** A method reference to an action returning
  `some AsyncResponseEncodable` whose hidden type involves a **file-private**
  type (`render(PrivateTemplate())`), passed to a parameter typed
  `(C) -> (Request) async throws -> any AsyncResponseEncodable`: on 6.2.4
  one `swift-frontend` sits at 100% CPU (18 min observed, never finished).
  Narrowed in `Tests/CumulusCoreTests/RequestLocalTests.swift`: concrete
  return type → builds; controller and template internal → builds; private
  controller + internal template → builds; internal controller + private
  template → hangs. Qualifying `Group` or dropping an `await` changes nothing.
- **Corrected rule (root-cause probe, 2026-12-04).** This is #194: a
  Swift 6.2.4 SILGen thunk bug (fixed in 6.4.2) for converting a
  `-> some P` function reference to `-> any P`. It hangs when the
  underlying type involves a type of the module being compiled AND the
  `some` function is compiled with the conversion (same file per-file;
  anything under WMO). Private matters only because SwiftPM debug builds
  pass `-enable-testing`, which spares internal types; release builds hang
  on internal ones. Stdlib-only underlying types (`String`, `Int`) and
  generic parameters never hang. Four-line repro:
  `protocol P {}; struct Page: P {}; func g() -> some P { Page() };
  let f: () -> any P = g`.
- **`Resources`/`Resource` already have it on master** (their params are
  `any`); generated templates are internal, so apps escape it in debug
  builds and because routes live in their own file; release WMO builds hit
  it (#194's `-no-whole-module-optimization` workaround). Test files with a
  private `Template` beside a controller hit it in debug. Seven optional
  parameters cannot be overloaded away.
- **Never plan "switch `some` to `any`"** on a route initializer: it turns
  every existing call into that conversion and stops the Linux build at
  `RequestLocalTests.swift`. Add an `any` overload beside the `some` one.
  Probed with both on `Root` and `Get`: no ambiguity on either toolchain
  (concrete/`some` picks the generic, `-> any` picks the new one), all
  compile-fail wordings unchanged, prose-swift builds in both its current
  and its clean `any` form.
- **Lesson:** a public signature change needs a container build of the
  *whole test tree* before the plan is written — a macOS build proves
  nothing here, and the failure mode is a build that does not end, so give
  container builds a `timeout`.
- **Linux-confirmed for the form decoder:** `.running(port: 0)` (parallel
  cases fine, client follows redirects), the 1 MB limit numbers, the
  decoder wrapper, a real `ObjectID`, `import CumulusCore` from
  `CumulusFixturesTests` with `package` access, Foundation
  `replacingOccurrences` on `"\r"` / case-insensitive `"%0D%0A"`.
  `Date.ISO8601FormatStyle` parsing is lenient on both platforms
  (30 Feb → 2 Mar, `T25:00` → next day): format back and compare, or parse
  by hand.
- **Container traps:** `tar` of a macOS working directory adds `._*`
  AppleDouble files and `PublicTypeNameTests` then fails with "The file
  isn't in the correct format" — use `git archive`. A hung `docker run --rm`
  ends only when the compiler inside is killed (`docker exec <id> pkill -9
  swift-frontend`); removing containers by image filter is refused by the
  permission system, so name your containers.
- **Process:** a second planner and an implementer ran in the same worktree
  during this run and replaced `docs/plans/issue-208.md` and a same-named
  memory file. Run `git status` and re-read the plan before every write; if
  it is another run's plan, append an addendum, do not overwrite.

**Why:** CI is disabled, the deploy image is 6.2-noble, and this failure has
no error message to search for.

**How to apply:** cite #194 (not a new gap issue) for `Resources`, #211–#218 (new
test files with templates and controllers), and any routes-DSL signature
work. Related: [[cumulus-form-decoding-facts]], [[cumulus-routes-dsl-facts]],
[[probe-language-claims]], [[cumulus-swiftc-probe-method]].
