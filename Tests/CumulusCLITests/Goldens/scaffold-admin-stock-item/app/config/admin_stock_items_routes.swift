import CumulusCore

extension Routes {
    /// `/admin/stock_items`. Rails analogue:
    /// `namespace :admin do resources :stock_items end`.
    static let adminStockItems = Resources(
        in: Namespace("admin"),
        index: Admin.StockItemsController.index,
        new: Admin.StockItemsController.new,
        create: Admin.StockItemsController.create,
        show: Admin.StockItemsController.show,
        edit: Admin.StockItemsController.edit,
        update: Admin.StockItemsController.update,
        destroy: Admin.StockItemsController.destroy)
}
