import Vapor

/// The body every JSON error answers with: `{"error": "<message>"}`, Prose's
/// shape (ADR 0070 decision 4). Tests decode it.
///
/// Rails analogue: `render json: { error: e.message }` in a `rescue_from`
/// block (`Api::V1::BaseController`).
///
/// ```swift
/// #expect(try res.content.decode(JSONErrorBody.self) == JSONErrorBody(error: "Invalid API token"))
/// ```
public struct JSONErrorBody: Codable, Sendable, Equatable {
    /// The message.
    public var error: String

    /// A body holding `error`.
    public init(error: String) {
        self.error = error
    }
}
