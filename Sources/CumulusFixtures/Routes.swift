import CumulusCore
import Vapor

/// The fixture's route table (ADR 0010). Rails analogue: a dummy app's
/// `config/routes.rb` plus its `*_path` helpers — `Routes.root.path()`,
/// `Routes.notes.path(title)`, `Routes.reminders.editPath(id)`,
/// `Routes.profile.editPath()`.
enum Routes: RouteDefinition {
    static let root = Root(PagesController.home)
    static let notes = Resources(param: "title", show: NotesController.show)
    /// The form round trip (#211): its pages carry a form token.
    static let reminders = Resources(edit: RemindersController.edit, update: RemindersController.update)
    /// The file upload (#436, ADR 0069): a multipart form with `_method`.
    static let profile = Resource("profile", edit: ProfilesController.edit, update: ProfilesController.update)
        .acceptingUploads(upTo: "2mb")
    /// The broadcast stream the edit page subscribes to (#440, ADR 0071).
    static let live = Namespace("live")
    static let streams = Broadcasts("streams", in: live)

    static var body: some RouteContent {
        Group(before: LoadSiteContext()) {
            root
            notes
        }
        Group(before: StartFormToken()) {
            reminders
            profile
            streams
        }
    }
}
