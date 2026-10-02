import CumulusData

/// An example model — rename it, change it, or delete it; nothing uses it
/// yet. Rails analogue: `app/models/note.rb`, an `ActiveRecord::Base`.
///
/// `@Model("notes")` stores notes in the `notes` collection and generates,
/// at compile time, everything Rails reads from the schema at boot:
///
/// - `id: ObjectID` is required and is stored as Mongo's `_id`.
/// - Every stored property needs a type annotation or a literal default.
/// - A declared default (`pinned`) applies when a stored document lacks the
///   key, so adding a defaulted field needs no backfill.
/// - An optional (`Author.handle`) decodes as `nil` when missing and is left
///   out of the document when `nil`.
/// - `Note.fieldPath(\.author.name)` is `"author.name"` — the path queries
///   use, derived from the KeyPath rather than a string.
/// - `indexes` declares the index a lookup by title would use
///   (`Note.find(\.title, title, on: req.db)`); `cumulus db prepare`
///   creates it as `title_1`. The model is registered in
///   `app/config/configure.swift`.
///
/// The struct keeps its memberwise initializer:
/// `Note(id: ObjectID(), title: "Hi", body: "…", author: Author(name: "Ada"))`.
@Model("notes")
struct Note: Equatable {
    var id: ObjectID
    var title: String
    var body: String
    var pinned: Bool = false
    var author: Author

    static var indexes: [Index<Note>] { [Index(\.title)] }
}

/// Who wrote a `Note`, stored inside the note's own document rather than in
/// a collection of its own. Rails analogue: Mongoid's `embeds_one`.
///
/// Hold an `@Embedded` value non-optionally, as `Note.author` does; its
/// fields are then queryable through the parent.
@Embedded
struct Author: Equatable {
    var name: String
    var handle: String?
}
