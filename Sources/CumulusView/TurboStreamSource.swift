/// The `<turbo-stream-source>` element that subscribes a page to its
/// broadcast streams over server-sent events (ADR 0071 decision 1).
///
/// Rails analogue: turbo-rails' `turbo_stream_from "exports"`. The
/// subscription is a prop the controller signed, not a stream name:
///
/// ```html
/// @template(exports: [Export], updates: StreamSubscription)
/// <TurboStreamSource subscription={ updates } />
/// ```
///
/// It writes
/// `<turbo-stream-source src="/admin/streams?s=…"></turbo-stream-source>`
/// with the URL attribute-escaped. The URL is relative, so Turbo opens an
/// `EventSource`, which reconnects by itself after a restart or a deploy.
/// One element hears every name its subscription was signed for: use one
/// per page.
public struct TurboStreamSource: Template {
    private let subscription: StreamSubscription

    /// Renders the element for `subscription`.
    public init(subscription: StreamSubscription) {
        self.subscription = subscription
    }

    public func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw(#"<turbo-stream-source src=""#)
        buffer.escaped(subscription.path)
        buffer.raw(#""></turbo-stream-source>"#)
    }
}
