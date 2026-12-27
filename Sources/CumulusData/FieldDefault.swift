/// What a stored field reads as when a document lacks its key: one declared
/// default of a `@Model` or `@Embedded` struct. Generated code builds it; app
/// code has no use for it (ADR 0102 §2).
public struct FieldDefault<Root> {
    /// The key that is missing.
    package let path: FieldPath
    /// The value of a KeyPath at or inside that key, or `nil` when the
    /// KeyPath is neither.
    package let value: (PartialKeyPath<Root>) -> Any?
}

/// Macro support, not API: thrown by a struct's generated
/// `init(_cumulusDefaults:)`, which only reads the defaults and never makes a
/// value.
public struct _CumulusDefaultsRead: Error {
    public init() {}
}

/// Macro support, not API: the default of a property whose type is not
/// `@Embedded`.
public func _cumulusFieldDefault<Root, V>(
    _ value: V, at base: KeyPath<Root, V>, path: FieldPath
) -> FieldDefault<Root> {
    FieldDefault(path: path) { $0 == base ? value : nil }
}

/// Macro support, not API: the default of an `@Embedded` property, which also
/// answers for the fields inside it.
public func _cumulusFieldDefault<Root, V: Embedded>(
    _ value: V, at base: KeyPath<Root, V>, path: FieldPath
) -> FieldDefault<Root> {
    FieldDefault(path: path) { keyPath in
        if keyPath == base { return value }
        return embeddedKeyPath(keyPath, through: base).map { value[keyPath: $0] }
    }
}

/// Macro support, not API: the fallback for a property whose type is not
/// `@Embedded`; it holds no fields with defaults of their own.
public func _cumulusEmbeddedDefaults<Root, V>(
    through base: KeyPath<Root, V>, prefix: FieldPath
) -> [FieldDefault<Root>] { [] }

/// Macro support, not API: the defaults an `@Embedded` property's own type
/// declares, re-rooted at the parent. They apply when the sub-document is
/// stored and one of its keys is not.
public func _cumulusEmbeddedDefaults<Root, V: Embedded>(
    through base: KeyPath<Root, V>, prefix: FieldPath
) -> [FieldDefault<Root>] {
    V.fieldDefaults.map { inner in
        FieldDefault(path: prefix.appending(inner.path)) { keyPath in
            embeddedKeyPath(keyPath, through: base).flatMap(inner.value)
        }
    }
}

/// The KeyPath of `V` that `keyPath` takes after `base`, or `nil`.
private func embeddedKeyPath<Root, V: Embedded>(
    _ keyPath: PartialKeyPath<Root>, through base: KeyPath<Root, V>
) -> PartialKeyPath<V>? {
    V.fieldKeyPaths.first { (base as PartialKeyPath<Root>).appending(path: $0) == keyPath }
}
