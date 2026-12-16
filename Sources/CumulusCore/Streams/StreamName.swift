/// The name of a broadcast stream: what a page subscribes to and a job
/// broadcasts to (ADR 0071 decision 4).
///
/// Rails analogue: the string given to `turbo_stream_from` and
/// `broadcast_*_to`. Declare the app's names once, as static members, so a
/// typo is a compile error at every call site after the first:
///
/// ```swift
/// extension StreamName {
///     static let exports = StreamName("exports")
///     static func chat(_ id: ObjectID) -> StreamName { StreamName("chat_\(id.hexString)") }
/// }
/// ```
public struct StreamName: Hashable, Sendable {
    /// The name as signed into a subscription.
    package let name: String

    /// A stream called `name`. An empty name is a programming error and
    /// traps.
    public init(_ name: String) {
        precondition(!name.isEmpty, "a StreamName needs a non-empty name")
        self.name = name
    }
}
