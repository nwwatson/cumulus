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
        title = draft.title
        subtitle = draft.subtitle
        body = draft.body
        notes = draft.notes
        quantity = draft.quantity
        rank = draft.rank
        price = draft.price
        discount = draft.discount
        featured = draft.featured
        startsAt = draft.startsAt
        endsAt = draft.endsAt
        categoryID = draft.categoryID
        ownerID = draft.ownerID
        sku = draft.sku
    }
}
