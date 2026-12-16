/// A signed subscription to one or more broadcast streams: the relative URL
/// a `<turbo-stream-source>` opens, with the signed name list in its query
/// (ADR 0071 decision 6).
///
/// Rails analogue: the signed stream name `turbo_stream_from` writes into
/// its element. Here the controller signs it (CumulusCore's
/// `Broadcasts.subscription(to:on:)`) and passes it to the page as a prop,
/// because a template has no secrets and no request:
///
/// ```swift
/// render(AdminExportsIndex(exports: exports, updates: try Routes.adminStreams.subscription(to: .exports, on: req)))
/// ```
///
/// ```html
/// @template(exports: [Export], updates: StreamSubscription)
/// <TurboStreamSource subscription={ updates } />
/// ```
///
/// It has no public initializer, so a template cannot point the element
/// anywhere the framework did not sign.
public struct StreamSubscription: Sendable {
    /// The route's path plus `?s=<token>`: `/admin/streams?s=…`.
    package let path: String

    /// A subscription to `path`, which already carries its signed query.
    package init(path: String) {
        self.path = path
    }
}
