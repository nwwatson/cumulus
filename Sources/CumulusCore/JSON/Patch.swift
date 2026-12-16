/// One field of a partial-update body: absent, or set to a value (ADR 0070
/// decision 3).
///
/// Rails analogue: `post_params.key?(:subtitle)` before assigning, as
/// `Api::V1::PostsController#update` does. An optional field cannot tell
/// the two requests "leave the subtitle" (`{}`) and "clear it"
/// (`{"subtitle": null}`) apart; a `Patch` can:
///
/// ```swift
/// struct PostPatch: Decodable, Sendable {
///     var title: Patch<String>        // absent → .unchanged; "A" → .set("A"); null → 400
///     var subtitle: Patch<String?>    // absent → .unchanged; null → .set(nil)
/// }
///
/// let patch = try req.json(PostPatch.self)
/// patch.title.apply(to: &post.title)
/// patch.subtitle.apply(to: &post.subtitle)
/// ```
///
/// An absent key reads as ``unchanged`` through a `KeyedDecodingContainer`
/// overload CumulusCore declares, which the synthesized `init(from:)`
/// picks only when the file declaring the body type imports CumulusCore.
/// Without that import an absent key is a missing-key error.
public enum Patch<Value: Decodable & Sendable>: Decodable, Sendable {
    /// The key was absent: leave the field as it is.
    case unchanged
    /// The key was present: write this value (`nil` for a `null` when
    /// `Value` is optional).
    case set(Value)

    /// Decodes a present key's value as ``set(_:)``.
    public init(from decoder: any Decoder) throws {
        self = .set(try Value(from: decoder))
    }

    /// Writes the value into `field` when it was set; does nothing when
    /// the key was absent.
    public func apply(to field: inout Value) {
        if case .set(let value) = self { field = value }
    }
}

extension KeyedDecodingContainer {
    /// Decodes a ``Patch`` field: ``Patch/unchanged`` when `key` is absent,
    /// ``Patch/set(_:)`` with its value otherwise. Rails analogue:
    /// `params.key?(key)`.
    public func decode<Value>(_ type: Patch<Value>.Type, forKey key: Key) throws -> Patch<Value> {
        guard contains(key) else { return .unchanged }
        return .set(try decode(Value.self, forKey: key))
    }
}
