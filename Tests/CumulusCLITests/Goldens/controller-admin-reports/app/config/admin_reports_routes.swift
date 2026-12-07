import CumulusCore

extension Routes {
    /// `/admin/reports`. Rails analogue: `namespace :admin do resources
    /// :reports, only: [:index, :show, :edit] end`.
    static let adminReports = Resources(
        in: Namespace("admin"),
        index: Admin.ReportsController.index,
        show: Admin.ReportsController.show,
        edit: Admin.ReportsController.edit)

    /// `/admin/reports/about`. Rails analogue: `get "admin/reports/about"`.
    static let adminReportsAbout = Get("admin/reports/about", Admin.ReportsController.about)
}
