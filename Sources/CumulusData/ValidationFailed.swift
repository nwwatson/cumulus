import CumulusCore
import Vapor

/// A `create(on:)` or `save(on:)` refused because the model is invalid.
/// Nothing was written, and the model value is unstamped: it holds what it
/// was given plus whatever its hooks changed (ADR 0026 §2).
///
/// ```swift
/// do {
///     try await post.create(on: req.db)
/// } catch let invalid as ValidationFailed<Post> {
///     // invalid.errors[\.title]       → ["can't be blank"]
///     // invalid.errors.fullMessages   → ["Title can't be blank"]
/// }
/// ```
///
/// Rails analogue: `ActiveRecord::RecordInvalid` from `save!`. The
/// divergence: there is no `save -> Bool` with `record.errors`, because a
/// struct could only hold errors in a stored property (ADR 0026 §2). It is
/// not an `AbortError`: a controller catches it and decides the response
/// (ADR 0027 §4); left uncaught it is a 500.
public struct ValidationFailed<M: Model>: Error, Sendable, CustomStringConvertible {
    /// What is wrong, by field.
    public let errors: ValidationErrors<M>

    package init(errors: ValidationErrors<M>) {
        self.errors = errors
    }

    /// `Validation failed: Title can't be blank, Slug has already been taken`.
    public var description: String {
        "Validation failed: " + errors.fullMessages.joined(separator: ", ")
    }
}

/// Inside `Group(errors: .json)`: a 422 whose message is ``errors``' full
/// messages as one sentence, Rails' `full_messages.to_sentence` (ADR 0070
/// decision 4).
extension ValidationFailed: JSONErrorDescribing {
    package var status: HTTPResponseStatus { .unprocessableEntity }

    /// "Title can't be blank", "A and B", "A, B, and C".
    package var message: String {
        let messages = errors.fullMessages
        switch messages.count {
        case 0: return ""
        case 1: return messages[0]
        case 2: return "\(messages[0]) and \(messages[1])"
        default: return messages.dropLast().joined(separator: ", ") + ", and " + messages[messages.count - 1]
        }
    }
}
