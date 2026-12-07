import CumulusTesting
import CumulusView
import Testing

@testable import App

/// The post forms, rendered and read back as a browser would submit them (ADR
/// 0028 decision 2): a misspelt field name fails `decode` here, not in
/// production. No database.
@Suite("Admin post forms")
struct AdminPostsFormTests {
    private let context = RenderContext(csrfToken: "test")

    @Test("the new form decodes as Draft and gives the post back")
    func newFormRoundTrips() throws {
        let record = App.Post.filled
        let page = AdminPostsNew(post: record, errors: [])
        let html = page.renderedHTML(context: context)
        let form = try RenderedForm(html, id: "post_form")
        let draft = try form.decode(App.Post.Draft.self)
        #expect(form.unsetFields(of: draft).isEmpty)
        #expect(form["authenticity_token"] == "test")
        #expect(form["_method"] == nil)
        var saved = record
        saved.apply(draft)
        #expect(saved == record)
    }

    @Test("the edit form decodes as Draft and gives the post back")
    func editFormRoundTrips() throws {
        let record = App.Post.filled
        let page = AdminPostsEdit(post: record, errors: [])
        let html = page.renderedHTML(context: context)
        let form = try RenderedForm(html, id: "post_form")
        let draft = try form.decode(App.Post.Draft.self)
        #expect(form.unsetFields(of: draft).isEmpty)
        #expect(form["authenticity_token"] == "test")
        #expect(form["_method"] == "patch")
        var saved = record
        saved.apply(draft)
        #expect(saved == record)
    }

    @Test("the new form shows its errors in the error box")
    func newFormShowsErrors() {
        let page = AdminPostsNew(post: .filled, errors: ["Something is wrong"])
        let html = page.renderedHTML(context: context)
        #expect(html.contains("<li>Something is wrong</li>"))
    }

    @Test("the delete form deletes the post")
    func deleteFormDeletes() throws {
        let page = AdminPostsShow(post: .filled)
        let html = page.renderedHTML(context: context)
        let form = try RenderedForm(html, id: "delete_post_form")
        #expect(form["_method"] == "delete")
        #expect(form["authenticity_token"] == "test")
    }
}
