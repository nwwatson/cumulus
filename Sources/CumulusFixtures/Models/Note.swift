import CumulusData

/// A tiny persisted document — the fixture app's stand-in for a dummy-app
/// `ActiveRecord` model.
///
/// The only place `@Model` and `@Embedded` (#102, ADR 0013) are
/// integration-tested against a real Mongo: `id` is stored as `"_id"`,
/// `pinned`'s default applies to a document that lacks the key, and
/// `author` is a sub-document whose fields resolve as `\.author.name`. It
/// declares one index (#106), `title_1`, for `NotesController`'s lookup by
/// title; `db prepare` creates it. Its one validation, `title` present,
/// is the JSON API's `ValidationFailed` (#439).
@Model("notes")
struct Note: Equatable {
    var id: ObjectID
    var title: String
    var body: String
    var pinned: Bool = false
    var author: Author

    static var indexes: [Index<Note>] { [Index(\.title)] }

    /// A note needs a title: the JSON API's 422 (#439).
    static var validations: [ValidationRule<Note>] { [.presence(\.title)] }
}

/// Who wrote a `Note` — stored inline in the note's document, not in a
/// collection of its own. Rails analogue: Mongoid's `embeds_one`.
@Embedded
struct Author: Equatable {
    var name: String
    var handle: String?
}
