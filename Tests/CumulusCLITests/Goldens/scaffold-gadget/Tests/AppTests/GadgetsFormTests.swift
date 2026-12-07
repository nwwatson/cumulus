import CumulusTesting
import CumulusView
import Testing

@testable import App

/// The gadget forms, rendered and read back as a browser would submit them (ADR
/// 0028 decision 2): a misspelt field name fails `decode` here, not in
/// production. No database.
@Suite("Gadget forms")
struct GadgetsFormTests {
    private let context = RenderContext(csrfToken: "test")

    @Test("the new form decodes as Draft and gives the gadget back")
    func newFormRoundTrips() throws {
        let gadget = Gadget.filled
        let page = GadgetsNew(gadget: gadget, errors: [])
        let html = page.renderedHTML(context: context)
        let form = try RenderedForm(html, id: "gadget_form")
        let draft = try form.decode(Gadget.Draft.self)
        #expect(form.unsetFields(of: draft).isEmpty)
        #expect(form["authenticity_token"] == "test")
        #expect(form["_method"] == nil)
        var saved = gadget
        saved.apply(draft)
        #expect(saved == gadget)
    }

    @Test("the edit form decodes as Draft and gives the gadget back")
    func editFormRoundTrips() throws {
        let gadget = Gadget.filled
        let page = GadgetsEdit(gadget: gadget, errors: [])
        let html = page.renderedHTML(context: context)
        let form = try RenderedForm(html, id: "gadget_form")
        let draft = try form.decode(Gadget.Draft.self)
        #expect(form.unsetFields(of: draft).isEmpty)
        #expect(form["authenticity_token"] == "test")
        #expect(form["_method"] == "patch")
        var saved = gadget
        saved.apply(draft)
        #expect(saved == gadget)
    }

    @Test("the new form shows its errors in the error box")
    func newFormShowsErrors() {
        let page = GadgetsNew(gadget: .filled, errors: ["Something is wrong"])
        let html = page.renderedHTML(context: context)
        #expect(html.contains("<li>Something is wrong</li>"))
    }

    @Test("the delete form deletes the gadget")
    func deleteFormDeletes() throws {
        let page = GadgetsShow(gadget: .filled)
        let html = page.renderedHTML(context: context)
        let form = try RenderedForm(html, id: "delete_gadget_form")
        #expect(form["_method"] == "delete")
        #expect(form["authenticity_token"] == "test")
    }
}
