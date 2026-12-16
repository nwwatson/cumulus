import CumulusCore
import Vapor

/// A profile form with a file input (#436, ADR 0069 decisions 4 and 5).
/// Rails analogue: `ProfilesController#edit` and `#update` on
/// `resource :profile`.
///
/// The fixture's one upload: `edit` renders a `multipart/form-data` form
/// that POSTs `_method=patch`, and `update` decodes `Draft` with `req.form`
/// and redirects to the edit page with a notice naming what arrived. No
/// model and no storage: the file is spooled and removed with the request.
/// `edit` returns the concrete `Rendered<ProfilesEdit>`, not
/// `some AsyncResponseEncodable`, which Swift 6.2.4 can hang on (#194).
struct ProfilesController: Controller {
    /// What the profile form sets.
    struct Draft: Decodable, Sendable {
        var name: String
        /// `nil` when the file input was left empty.
        var avatar: UploadedFile?
    }

    func edit(_ req: Request) async throws -> Rendered<ProfilesEdit> {
        render(ProfilesEdit())
    }

    func update(_ req: Request) async throws -> FormOutcome {
        let draft = try req.form(Draft.self)
        let file = draft.avatar.map { "\($0.filename), \($0.byteCount) bytes" } ?? "no file"
        return .redirect(to: Routes.profile.editPath(), notice: "Saved \(draft.name) with \(file).")
    }
}
