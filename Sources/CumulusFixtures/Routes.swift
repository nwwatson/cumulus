import CumulusCore
import Vapor

/// The fixture's route table (ADR 0010). Rails analogue: a dummy app's
/// `config/routes.rb` plus its `*_path` helpers — `Routes.root.path()`,
/// `Routes.notes.path(title)`.
enum Routes: RouteDefinition {
    static let root = Root(PagesController.home)
    static let notes = Resources(param: "title", show: NotesController.show)

    static var body: some RouteContent {
        Group(before: LoadSiteContext()) {
            root
            notes
        }
    }
}
