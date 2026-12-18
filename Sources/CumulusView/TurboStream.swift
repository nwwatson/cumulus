/// One `<turbo-stream>` element: an action, a target element id and, for
/// every action but `remove`, a template to render inside its `<template>`.
///
/// Rails analogue: turbo-rails' `turbo_stream` tag builder,
/// `turbo_stream.append("comments", partial: "comments/comment")`. A write
/// action hands these to `FormOutcome.stream(_:orRedirect:)` (CumulusCore),
/// which renders them for a Turbo request and redirects every other one
/// (ADR 0063):
///
/// ```swift
/// return .stream(
///     .append("comments", CommentRow(comment: comment)),
///     orRedirect: Routes.posts.path(post.slug))
/// ```
///
/// The target is the `id` of an element the page's template wrote
/// (`<ul id="comments">`, `id="comment_{ comment.id.hexString }"`); nothing
/// checks that the two agree. The template is a typed component, so a wrong
/// prop is a compile error. Nothing renders when the value is made: it
/// renders when the response is encoded, with the request's
/// `RenderContext`.
///
/// **Stream components, not pages.** A template that declares `@layout`
/// renders its whole layout inside the `<template>`. Nothing in the type
/// system tells a page from a component, so this is not checked (ADR 0063
/// decision 4).
///
/// **Broadcasts** are the second consumer (ADR 0071): a job hands the same
/// values to `app.cumulus.streams.broadcast(to:_:)` (CumulusCore), which
/// renders them once with the application's context and sends them to every
/// page subscribed to the stream.
///
/// Markup comes only from a template. There is no raw-HTML factory and no
/// `SafeHTML` overload; streamed text goes through ``append(_:text:)``,
/// which escapes it.
///
/// Only `append`, `replace` and `remove`, the actions the ports have pulled.
/// Others are added when an app needs one (ADR 0063 decision 1).
public struct TurboStream: Sendable {
    private enum Action: Sendable {
        case append
        case replace
        case remove
    }

    private let action: Action
    private let target: String
    /// `nil` only for `remove`, which has no `<template>`.
    private let content: (any Template)?

    private init(action: Action, target: String, content: (any Template)?) {
        self.action = action
        self.target = target
        self.content = content
    }

    /// Appends `content` to the end of the element whose id is `target`.
    ///
    /// Rails analogue: `turbo_stream.append(target, …)`.
    public static func append(_ target: String, _ content: some Template) -> TurboStream {
        TurboStream(action: .append, target: target, content: content)
    }

    /// Appends `text`, HTML-escaped, to the element whose id is `target`:
    /// `<` becomes `&lt;`, and Turbo appends a text node. For streamed text
    /// such as an AI answer's chunks (ADR 0071 decision 7).
    ///
    /// Rails has no counterpart: Prose's `html:` chunk, which parsed model
    /// output as HTML, is the defect this replaces.
    public static func append(_ target: String, text: String) -> TurboStream {
        TurboStream(action: .append, target: target, content: EscapedText(text: text))
    }

    /// Replaces the element whose id is `target`, itself included, with
    /// `content`.
    ///
    /// Rails analogue: `turbo_stream.replace(target, …)`.
    public static func replace(_ target: String, _ content: some Template) -> TurboStream {
        TurboStream(action: .replace, target: target, content: content)
    }

    /// Removes the element whose id is `target`. Nothing happens when the
    /// page has no such element, so a `remove` is safe to send unconditionally.
    ///
    /// Rails analogue: `turbo_stream.remove(target)`. It renders
    /// `<turbo-stream action="remove" target="…"></turbo-stream>`, with no
    /// `<template>`.
    public static func remove(_ target: String) -> TurboStream {
        TurboStream(action: .remove, target: target, content: nil)
    }

    /// Writes
    /// `<turbo-stream action="…" target="…"><template>…</template></turbo-stream>`
    /// into `buffer`, the target attribute-escaped and the template's own
    /// markup written straight into the same buffer (ADR 0004). A `remove`
    /// writes `<turbo-stream action="remove" target="…"></turbo-stream>`
    /// instead.
    ///
    /// `package`: `FormOutcome` (CumulusCore) and the framework's tests call
    /// it; an app hands the value to `.stream` instead.
    package func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        switch action {
        case .append: buffer.raw(#"<turbo-stream action="append" target=""#)
        case .replace: buffer.raw(#"<turbo-stream action="replace" target=""#)
        case .remove: buffer.raw(#"<turbo-stream action="remove" target=""#)
        }
        buffer.escaped(target)
        guard let content else {
            buffer.raw(#""></turbo-stream>"#)
            return
        }
        buffer.raw(#""><template>"#)
        content.render(into: &buffer, context: context)
        buffer.raw("</template></turbo-stream>")
    }
}

/// The content of ``TurboStream/append(_:text:)``: its text, escaped.
private struct EscapedText: Template {
    let text: String

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.text(text)
    }
}
