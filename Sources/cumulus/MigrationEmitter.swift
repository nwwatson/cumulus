/// Writes `app/migrations/<Name>.swift` for `cumulus g migration` (ADR
/// 0119). Rails analogue: the `migration.rb` template of `bin/rails generate
/// migration`, without a timestamp: the list in `configure.swift` is the
/// order.
enum MigrationEmitter {
    /// `app/migrations/AddSlugs.swift`.
    static func path(_ type: String) -> String { "app/migrations/\(type).swift" }

    /// The migration file: an empty `run(on:)`, with an example in comments.
    /// It has no test: what to check depends on the change.
    static func migration(_ type: String) -> String {
        var lines = ["import CumulusData", ""]
        lines += SwiftLayout.docComment(
            "Changes documents that are already stored. Rails analogue: "
                + "`db/migrate/*_\(GeneratorNames.underscore(type)).rb`. `cumulus db prepare` runs it once "
                + "per database. If it stops halfway it starts again from the beginning, so it must be "
                + "safe to repeat.",
            indent: 0)
        lines += [
            "struct \(type): Migration {",
            "    // Copy the model here with only the fields this migration reads or",
            "    // changes, as they are stored today. It then still compiles after the",
            "    // model in app/models changes. For example:",
            "    //",
            "    // @Model(\"posts\")",
            "    // struct Post {",
            "    //     var id: ObjectID",
            "    //     var title: String",
            "    //     var slug: String?",
            "    // }",
            "",
            "    func run(on db: Database) async throws {",
            "        // Look only for documents that still need the change, and write with",
            "        // `updateAll`. `save` throws here: it would delete every field that",
            "        // the copy above leaves out. For example:",
            "        //",
            "        // for try await post in Post.where(\\.slug == nil).each(on: db) {",
            "        //     try await Post.where(\\.id == post.id, \\.slug == nil)",
            "        //         .updateAll(.set(\\.slug, to: post.title.lowercased()), on: db)",
            "        // }",
            "    }",
            "}",
        ]
        return lines.joined(separator: "\n") + "\n"
    }
}
