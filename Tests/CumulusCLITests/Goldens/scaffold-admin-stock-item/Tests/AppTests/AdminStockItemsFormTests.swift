import CumulusTesting
import CumulusView
import Testing

@testable import App

/// The stock item forms, rendered and read back as a browser would submit them
/// (ADR 0028 decision 2): a misspelt field name fails `decode` here, not in
/// production. No database.
@Suite("Admin stock item forms")
struct AdminStockItemsFormTests {
    private let context = RenderContext(csrfToken: "test")

    @Test("the new form decodes as Draft and gives the stock item back")
    func newFormRoundTrips() throws {
        let stockItem = StockItem.filled
        let page = AdminStockItemsNew(stockItem: stockItem, errors: [])
        let html = page.renderedHTML(context: context)
        let form = try RenderedForm(html, id: "stock_item_form")
        let draft = try form.decode(StockItem.Draft.self)
        #expect(form.unsetFields(of: draft).isEmpty)
        #expect(form["authenticity_token"] == "test")
        #expect(form["_method"] == nil)
        var saved = stockItem
        saved.apply(draft)
        #expect(saved == stockItem)
    }

    @Test("the edit form decodes as Draft and gives the stock item back")
    func editFormRoundTrips() throws {
        let stockItem = StockItem.filled
        let page = AdminStockItemsEdit(stockItem: stockItem, errors: [])
        let html = page.renderedHTML(context: context)
        let form = try RenderedForm(html, id: "stock_item_form")
        let draft = try form.decode(StockItem.Draft.self)
        #expect(form.unsetFields(of: draft).isEmpty)
        #expect(form["authenticity_token"] == "test")
        #expect(form["_method"] == "patch")
        var saved = stockItem
        saved.apply(draft)
        #expect(saved == stockItem)
    }

    @Test("the new form shows its errors in the error box")
    func newFormShowsErrors() {
        let page = AdminStockItemsNew(stockItem: .filled, errors: ["Something is wrong"])
        let html = page.renderedHTML(context: context)
        #expect(html.contains("<li>Something is wrong</li>"))
    }

    @Test("the delete form deletes the stock item")
    func deleteFormDeletes() throws {
        let page = AdminStockItemsShow(stockItem: .filled)
        let html = page.renderedHTML(context: context)
        let form = try RenderedForm(html, id: "delete_stock_item_form")
        #expect(form["_method"] == "delete")
        #expect(form["authenticity_token"] == "test")
    }
}
