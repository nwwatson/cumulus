import CumulusData
import Foundation

/// A stock item. Rails analogue: `app/models/stock_item.rb`, from
/// `bin/rails generate model`.
@Model("stock_items")
struct StockItem: Equatable {
    var id: ObjectID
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
    var createdAt: Date
    var updatedAt: Date

    static var indexes: [Index<StockItem>] {
        [Index(\.rank), Index(\.categoryID), Index(\.ownerID), Index(\.sku, unique: true)]
    }

    static var validations: [ValidationRule<StockItem>] {
        [.presence(\.title), .presence(\.body), .presence(\.sku), .unique(\.sku)]
    }
}

extension StockItem {
    /// A stock item with every field empty or nil: the new form's starting
    /// point. Rails analogue: `StockItem.new`.
    init() {
        let now = Date()
        self.init(
            id: ObjectID(), title: "", subtitle: nil, body: "", notes: nil, quantity: 0, rank: nil, price: 0,
            discount: nil, featured: false, startsAt: now, endsAt: nil, categoryID: ObjectID(), ownerID: nil,
            sku: "", createdAt: now, updatedAt: now)
    }
}
