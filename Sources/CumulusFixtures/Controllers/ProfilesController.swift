import CumulusCore
import CumulusData
import Vapor

/// The profile form with a file input (#436, #437; ADR 0069 decisions 4, 5
/// and 9). Rails analogue: `ProfilesController#edit` and `#update` on
/// `resource :profile`, with `has_one_attached :avatar`.
///
/// `edit` renders the stored profile, if any, with its avatar, in a
/// `multipart/form-data` form that POSTs `_method=patch`. `update` decodes
/// `Draft` with `req.form` and stores the avatar through
/// `req.attachments.attach`, creating the profile on the first save: a file
/// that is not a raster image, or a blank name, re-renders the form with a
/// 422 and the old avatar kept; otherwise it redirects to the edit page
/// with a notice. `edit` returns the concrete `Rendered<ProfilesEdit>`, not
/// `some AsyncResponseEncodable`, which Swift 6.2.4 can hang on (#194).
struct ProfilesController: Controller {
    /// What the profile form sets.
    struct Draft: Decodable, Sendable {
        var name: String
        /// `nil` when the file input was left empty.
        var avatar: UploadedFile?
    }

    func edit(_ req: Request) async throws -> Rendered<ProfilesEdit> {
        render(ProfilesEdit(profile: try await Profile.first(on: req.db), errors: []))
    }

    func update(_ req: Request) async throws -> FormOutcome {
        let draft = try req.form(Draft.self)
        let existing = try await Profile.first(on: req.db)
        var profile = existing ?? Profile(id: ObjectID(), name: "", avatar: nil)
        profile.name = draft.name
        do {
            try await req.attachments.attach(draft.avatar, to: \.avatar, of: &profile, on: req.db) {
                profile in
                if existing == nil {
                    try await profile.create(on: req.db)
                } else {
                    try await profile.save(on: req.db)
                }
            }
        } catch let failed as ValidationFailed<Profile> {
            return .invalid(render(ProfilesEdit(profile: profile, errors: failed.errors.fullMessages)))
        }
        return .redirect(to: Routes.profile.editPath(), notice: "Saved \(profile.name).")
    }
}
