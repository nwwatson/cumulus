import CumulusCore
import CumulusData
import Vapor

extension Admin {
    /// Lists, shows, creates, edits and deletes stock items. Rails analogue:
    /// `Admin::StockItemsController` from `bin/rails generate scaffold`.
    struct StockItemsController: Controller {
        func index(_ req: Request) async throws -> some AsyncResponseEncodable {
            render(AdminStockItemsIndex(stockItems: try await StockItem.all(on: req.db)))
        }

        func show(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
            render(AdminStockItemsShow(stockItem: try await StockItem.find(\.id, id, on: req.db)))
        }

        func new(_ req: Request) async throws -> some AsyncResponseEncodable {
            render(AdminStockItemsNew(stockItem: StockItem(), categoryID: "", errors: []))
        }

        func create(_ req: Request) async throws -> FormOutcome {
            var stockItem = StockItem()
            stockItem.apply(try req.form(StockItem.Draft.self))
            do {
                try await stockItem.create(on: req.db)
            } catch let failed as ValidationFailed<StockItem> {
                return .invalid(
                    render(
                        AdminStockItemsNew(
                            stockItem: stockItem, categoryID: stockItem.categoryID.hexString,
                            errors: failed.errors.fullMessages)))
            }
            return .redirect(
                to: Routes.adminStockItems.path(stockItem.id), notice: "Stock item was successfully created.")
        }

        func edit(_ req: Request, id: ObjectID) async throws -> some AsyncResponseEncodable {
            render(AdminStockItemsEdit(stockItem: try await StockItem.find(\.id, id, on: req.db), errors: []))
        }

        func update(_ req: Request, id: ObjectID) async throws -> FormOutcome {
            var stockItem = try await StockItem.find(\.id, id, on: req.db)
            stockItem.apply(try req.form(StockItem.Draft.self))
            do {
                try await stockItem.save(on: req.db)
            } catch let failed as ValidationFailed<StockItem> {
                return .invalid(
                    render(AdminStockItemsEdit(stockItem: stockItem, errors: failed.errors.fullMessages)))
            }
            return .redirect(
                to: Routes.adminStockItems.path(stockItem.id), notice: "Stock item was successfully updated.")
        }

        func destroy(_ req: Request, id: ObjectID) async throws -> FormOutcome {
            try await StockItem.find(\.id, id, on: req.db).delete(on: req.db)
            return .redirect(
                to: Routes.adminStockItems.path(), notice: "Stock item was successfully destroyed.")
        }
    }
}
