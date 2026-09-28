# 0014 — `@slot(name)` reads the name in scope, not `self.name`

**Status:** accepted · 2026-09-28 · extends 0009 (does not supersede it)

ADR 0009 says `@slot(name)` emits `self.name?.render(into:context:)` so that `@if let head { … @slot(head) … }` compiles when the unwrapped local shadows the stored property. It compiles, but Swift 6.4 and 6.2.4 both report `value 'head' was defined but never used; consider replacing with boolean test` on the `if let`, because nothing reads the local; under this package's `treatAllWarnings(as: .error)` that fails the compiled-golden corpus, and in an app it warns on every layout that wraps a slot. Without `self.` the same shape is `cannot use optional chaining on non-optional value of type 'Slot'`.

`@slot(name)` therefore emits `(name as Slot?)?.render(into: &buffer, context: context)`. Outside an `if let` the expression reads the stored `Slot?` unchanged; inside one it reads the unwrapped local, promoted back to `Slot?`, which is the same value and uses the binding. The `as` is an implicit optional promotion, never a cast that can fail, and no warning is reported in either position or inside a `Slot { … }` closure (probed with `-warnings-as-errors` on both toolchains, #29). A template that shadows a slot's name with a value of another type — `@for head in heads { @slot(head) }` — is a Swift error at the template line (`'Int' is not convertible to 'Slot?'`), which is the right answer for a template that has confused two things called `head`.

Nothing else in 0009 changes: the declaration, the placement rule, the fill sequence and the memberwise defaults are as written. Pinned by `SourceLocationTests.aNamedSlotRendersBareAndInsideIfLetWithoutAWarning` and the golden `layout-named-slot-filled/layouts/page.expected.swift`.
