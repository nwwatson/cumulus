/// A struct stored as a sub-document of a model — what `@Embedded` conforms
/// a type to. Rails analogue: Mongoid's `embeds_one` (ADR 0013 §6).
///
/// Hold an embedded value **non-optionally** (`var typography: Typography`)
/// and give its fields defaults instead: a parent resolves
/// `\.typography.headingFont` to `"typography.headingFont"` by composing
/// through this type's own `fieldPath(_:)`, and optional chaining
/// (`\.typography?.headingFont`) cannot be composed generically, so an
/// optional embedded value is stored and decoded but its fields resolve to
/// no path. The macro cannot diagnose that — it sees only the parent's
/// syntax, not whether `Typography` is `@Embedded`. Arrays of embedded
/// values are stored but not path-queryable either.
///
/// Write `@Embedded` rather than conforming by hand; every requirement is
/// generated.
public protocol Embedded: Codable, Sendable {
    /// Every KeyPath `fieldPath(_:)` resolves, including those composed
    /// through nested `@Embedded` values — what a parent composes with.
    static var fieldKeyPaths: [PartialKeyPath<Self>] { get }

    /// The BSON path of a stored property relative to this sub-document, or
    /// `nil` when `keyPath` is not one (ADR 0013 §2).
    static func fieldPath(_ keyPath: PartialKeyPath<Self>) -> FieldPath?

    /// The declared defaults, by the key each stands in for when a stored
    /// document lacks it; `pluck` reads them, so a missing key gives what a
    /// whole read gives (ADR 0102 §2). `@Embedded` generates it.
    static var fieldDefaults: [FieldDefault<Self>] { get }
}

/// Macro support, not API: the fallback for a property whose type is not
/// `@Embedded` — there is nothing to compose through.
public func _cumulusEmbeddedFieldPath<Root, V>(
    _ keyPath: PartialKeyPath<Root>, through base: KeyPath<Root, V>, prefix: FieldPath
) -> FieldPath? { nil }

/// Macro support, not API: the `V: Embedded` overload wins by specificity
/// when the property's type is an `@Embedded` struct, and resolves
/// `keyPath` through the embedded type's own `fieldPath(_:)`.
public func _cumulusEmbeddedFieldPath<Root, V: Embedded>(
    _ keyPath: PartialKeyPath<Root>, through base: KeyPath<Root, V>, prefix: FieldPath
) -> FieldPath? {
    for sub in V.fieldKeyPaths where (base as PartialKeyPath<Root>).appending(path: sub) == keyPath {
        return V.fieldPath(sub).map(prefix.appending)
    }
    return nil
}

/// Macro support, not API: the fallback for a property whose type is not
/// `@Embedded` — it contributes no nested KeyPaths.
public func _cumulusEmbeddedKeyPaths<Root, V>(through base: KeyPath<Root, V>) -> [PartialKeyPath<Root>] {
    []
}

/// Macro support, not API: an `@Embedded` property's own resolvable
/// KeyPaths, re-rooted at the parent.
public func _cumulusEmbeddedKeyPaths<Root, V: Embedded>(
    through base: KeyPath<Root, V>
) -> [PartialKeyPath<Root>] {
    V.fieldKeyPaths.compactMap { (base as PartialKeyPath<Root>).appending(path: $0) }
}
