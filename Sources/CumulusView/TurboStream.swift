/// One `<turbo-stream>` element: an action, a target element id and a
/// template to render inside its `<template>`.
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
/// Only `append` and `replace`, the two actions M4 uses. Others are added
/// when an app needs one.
public struct TurboStream: Sendable {
    private enum Action: Sendable {
        case append
        case replace
    }

    private let action: Action
    private let target: String
    private let content: any Template

    private init(action: Action, target: String, content: any Template) {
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

    /// Replaces the element whose id is `target`, itself included, with
    /// `content`.
    ///
    /// Rails analogue: `turbo_stream.replace(target, …)`.
    public static func replace(_ target: String, _ content: some Template) -> TurboStream {
        TurboStream(action: .replace, target: target, content: content)
    }

    /// Writes
    /// `<turbo-stream action="…" target="…"><template>…</template></turbo-stream>`
    /// into `buffer`, the target attribute-escaped and the template's own
    /// markup written straight into the same buffer (ADR 0004).
    ///
    /// `package`: `FormOutcome` (CumulusCore) and the framework's tests call
    /// it; an app hands the value to `.stream` instead.
    package func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        switch action {
        case .append: buffer.raw(#"<turbo-stream action="append" target=""#)
        case .replace: buffer.raw(#"<turbo-stream action="replace" target=""#)
        }
        buffer.escaped(target)
        buffer.raw(#""><template>"#)
        content.render(into: &buffer, context: context)
        buffer.raw("</template></turbo-stream>")
    }
}
