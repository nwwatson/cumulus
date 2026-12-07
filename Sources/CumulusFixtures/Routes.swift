import CumulusCore
import Vapor

/// The fixture's route table (ADR 0010). Rails analogue: a dummy app's
/// `config/routes.rb` plus its `*_path` helpers — `Routes.root.path()`,
/// `Routes.notes.path(title)`, `Routes.reminders.editPath(id)`.
enum Routes: RouteDefinition {
    static let root = Root(PagesController.home)
    static let notes = Resources(param: "title", show: NotesController.show)
    /// The form round trip (#211): its pages carry a form token.
    static let reminders = Resources(edit: RemindersController.edit, update: RemindersController.update)

    static var body: some RouteContent {
        Group(before: LoadSiteContext()) {
            root
            notes
        }
        Group(before: StartFormToken()) {
            reminders
        }
    }
}
