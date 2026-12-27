# 0021 — An optional `@Embedded` property is not a compile-time error; paths through it trap at runtime

**Status:** accepted · 2026-11-10 · extends 0013 §1 and §6 (does not supersede it) · amended by 0111 (a query through an optional throws when it runs; an index or a validation rule still traps)

ADR 0013 §1 lists three compile-time diagnostics for `@Model`: no `id: ObjectID`, a stored property that isn't `Codable`, and an optional `@Embedded` property. The third cannot be produced, and §6's "must be non-optional" is guidance, not an enforced rule. The list has two producible entries, not three.

A macro sees only the syntax of the declaration it is attached to. In `var t: Typography?` the parent sees a type name and an optional marker; it cannot learn that `Typography` is `@Embedded`. The three type-level workarounds were probed in #102 (Swift 6.4 and 6.2.4) and none produced an error: an unavailable constrained overload, the same with `@_disfavoredOverload` on the fallback, and an unavailable conditional `extension Optional: Embedded`. The one-line reason from that issue is that Swift's overload ranking never selects an unavailable candidate while an available one exists, and a failing type check would land in the macro's expansion buffer rather than at the property. These are #102's results on its toolchains, not re-probed here.

What is true instead:

- An optional embedded value encodes and decodes like any optional `Codable` value, and the property itself resolves to its path. Pinned by `ModelMacroRuntimeTests.fieldPathTable` (`(\Kitchen.optionalTypography, "optionalTypography")`), `roundTripsThroughBSON` (the `Kitchen` fixture carries a non-nil `optionalTypography`) and `missingOptionalIsNil`.
- A path through it (`\.t?.x`) resolves to `nil`. Pinned by the same table's `(\Kitchen.optionalTypography?.headingFont, nil)`.
- That `nil` is §2's unresolvable KeyPath: `Predicate<M>.path(_:)` ends in a `preconditionFailure` with the message `"\(M.self) has no stored field for \(keyPath); paths into array elements and through optionals are not queryable (ADR 0013 §2)"`, reached where the predicate, sort, group or index is built. A debug build (`swift build`, `swift test`) prints that message as a `Fatal error:` line before it stops. A release build (`swift build -c release`, which the generated app's Dockerfile uses) stops at the same point without printing the message, so in production the failure names neither the model nor the path. The trap does not depend on the data: it fires whenever the code that builds the predicate, sort, group or index runs, so the mistake is expected to surface in development and in tests, where the message prints. Probe only (#134 plan and the review of #181, Swift 6.4.2 on macOS and 6.2.4 in `swift:6.2-noble`: a debug build prints `Fatal error: K has no stored field for \K.t?.x?; …`, an `-O` build prints no message), not yet pinned by a test; #180 asks for the pin.

**Decision.** Runtime-only enforcement is accepted. Guidance is unchanged: hold embedded values non-optionally and give their fields defaults.

**Rejected: a property-level marker.** §6's rejection stands. The macro could diagnose only a *marked* optional property; the unmarked `var t: Typography?` stays invisible unless the marker becomes mandatory for every embedded property, which moves the failure to a different mistake rather than removing it. There is also no Prose pull: the port holds no embedded value optionally. Revisit only if a port need for querying inside an optional sub-document appears.

Nothing else in 0013 changes.
