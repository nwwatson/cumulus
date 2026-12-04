/// The one-time messages a page shows: a `notice` after something worked, an
/// `alert` after something did not.
///
/// Rails analogue: `flash` (`flash[:notice]`, `flash[:alert]`). Templates
/// read it as `context.flash`:
///
/// ```html
/// @if let notice = context.flash.notice { <p>{ notice }</p> }
/// @if let alert = context.flash.alert { <p>{ alert }</p> }
/// ```
///
/// It diverges from Rails in holding exactly these two messages: no other
/// keys and no `flash.keep` (ADR 0029 decision 2). The name `Flash` stays
/// free for an app's component. Pulled by M2, ADR 0029.
public struct FlashMessages: Sendable, Equatable {
    /// The message after something worked, such as "Post created."
    public var notice: String?

    /// The message after something did not, such as "Invalid email or
    /// password."
    public var alert: String?

    /// Creates flash messages; both are `nil` by default.
    public init(notice: String? = nil, alert: String? = nil) {
        self.notice = notice
        self.alert = alert
    }
}
