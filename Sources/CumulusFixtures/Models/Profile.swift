import CumulusCore
import CumulusData

/// The one profile the fixture's upload form edits (#437, ADR 0069
/// decision 3): a name and an avatar stored as an ``Attachment``
/// sub-document. Rails analogue: a model with `has_one_attached :avatar`.
///
/// It declares no indexes, so it is not in `app.cumulus.models`.
@Model("profiles")
struct Profile {
    var id: ObjectID
    var name: String
    var avatar: Attachment?

    static var readonlyFields: [PartialKeyPath<Profile>] { [\.avatar] }

    static var validations: [ValidationRule<Profile>] {
        [.presence(\.name)]
    }
}
