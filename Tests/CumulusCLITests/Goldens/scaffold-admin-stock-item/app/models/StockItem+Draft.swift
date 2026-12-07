import CumulusCore
import CumulusData
import Foundation

extension StockItem {
    /// What the stock item form sends. Rails analogue:
    /// `params.expect(stock_item: [:title, :subtitle, :body, :notes, :quantity,
    /// :rank, :price, :discount, :featured, :starts_at, :ends_at, :category_id,
    /// :owner_id, :sku])`.
    struct Draft: Decodable, Sendable {
        var title: String
        var subtitle: String?
        var body: String
        var notes: String?
        var quantity: Int
        var rank: Int?
        var price: Double
        var discount: Double?
        var featured: Bool
        var startsAt: Date
        var endsAt: Date?
        var categoryID: ObjectID
        var ownerID: ObjectID?
        var sku: String
    }

    /// Copies every field of `draft`. A field the form leaves out is reset
    /// (ADR 0027 decision 3). Rails analogue:
    /// `assign_attributes(stock_item_params)`.
    mutating func apply(_ draft: Draft) {
        self.title = draft.title
        self.subtitle = draft.subtitle
        self.body = draft.body
        self.notes = draft.notes
        self.quantity = draft.quantity
        self.rank = draft.rank
        self.price = draft.price
        self.discount = draft.discount
        self.featured = draft.featured
        self.startsAt = draft.startsAt
        self.endsAt = draft.endsAt
        self.categoryID = draft.categoryID
        self.ownerID = draft.ownerID
        self.sku = draft.sku
    }
}
