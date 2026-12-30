import CumulusData

/// Changes documents that are already stored. Rails analogue:
/// `db/migrate/*_add_slugs.rb`. `cumulus db prepare` runs it once per database.
/// If it stops halfway it starts again from the beginning, so it must be safe
/// to repeat.
struct AddSlugs: Migration {
    // Copy the model here with only the fields this migration reads or
    // changes, as they are stored today. It then still compiles after the
    // model in app/models changes. For example:
    //
    // @Model("posts")
    // struct Post {
    //     var id: ObjectID
    //     var title: String
    //     var slug: String?
    // }

    func run(on db: Database) async throws {
        // Look only for documents that still need the change, and write with
        // `updateAll`. `save` throws here: it would delete every field that
        // the copy above leaves out. For example:
        //
        // for try await post in Post.where(\.slug == nil).each(on: db) {
        //     try await Post.where(\.id == post.id, \.slug == nil)
        //         .updateAll(.set(\.slug, to: post.title.lowercased()), on: db)
        // }
    }
}
