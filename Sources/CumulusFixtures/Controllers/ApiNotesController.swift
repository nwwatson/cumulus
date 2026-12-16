import CumulusCore
import CumulusData
import Vapor

/// A note as the fixture's JSON API answers it.
struct NoteJSON: Codable, Equatable, Sendable {
    var id: String
    var title: String
    var body: String
    var pinned: Bool
    var author: String
    /// The name of the token that made the request, from
    /// ``Current/apiTokenName``: proof the filter ran first.
    var token: String?

    init(_ note: Note) {
        id = note.id.hexString
        title = note.title
        body = note.body
        pinned = note.pinned
        author = note.author.name
        token = Current.apiTokenName.value
    }
}

/// The fixture's token-authenticated JSON API on ``Note`` (#439, ADR 0070):
/// `req.json` in, `JSONResponse` out, every error `{"error": …}` from the
/// route's `Group(errors: .json)`. Rails analogue: Prose's
/// `Api::V1::PostsController#create` and `#update`.
struct ApiNotesController: Controller {
    /// `POST /api/api_notes`'s body: every field required.
    struct NewNote: Decodable, Sendable {
        var title: String
        var body: String
        var author: String
    }

    /// `PATCH /api/api_notes/:id`'s body: a key the client leaves out is
    /// left unchanged (ADR 0070 decision 3).
    struct NotePatch: Decodable, Sendable {
        var title: Patch<String>
        var body: Patch<String>
        var pinned: Patch<Bool>

        enum CodingKeys: String, CodingKey { case title, body, pinned }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decode(Patch<String>.self, forKey: .title)
            body = try container.decode(Patch<String>.self, forKey: .body)
            pinned = try container.decode(Patch<Bool>.self, forKey: .pinned)
        }
    }

    /// Creates a note: 201 with it, or 422 `{"error": "Title can't be
    /// blank"}`.
    func create(_ req: Request) async throws -> JSONResponse<NoteJSON> {
        let new = try req.json(NewNote.self)
        var note = Note(id: ObjectID(), title: new.title, body: new.body, author: Author(name: new.author))
        try await note.create(on: req.db)
        return .created(NoteJSON(note))
    }

    /// Changes the fields the body names: 200 with the note, 404 when no
    /// note has `id`.
    func update(_ req: Request, id: ObjectID) async throws -> JSONResponse<NoteJSON> {
        let patch = try req.json(NotePatch.self)
        var note = try await Note.find(\.id, id, on: req.db)
        patch.title.apply(to: &note.title)
        patch.body.apply(to: &note.body)
        patch.pinned.apply(to: &note.pinned)
        try await note.save(on: req.db)
        return .ok(NoteJSON(note))
    }
}
