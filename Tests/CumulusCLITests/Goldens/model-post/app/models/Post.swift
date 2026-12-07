import CumulusData
import Foundation

/// A post. Rails analogue: `app/models/post.rb`, from
/// `bin/rails generate model`.
@Model("posts")
struct Post: Equatable {
    var id: ObjectID
    var title: String
    var body: String
    var publishedAt: Date?
    var slug: String
    var createdAt: Date
    var updatedAt: Date

    static var indexes: [Index<Post>] { [Index(\.slug, unique: true)] }

    static var validations: [ValidationRule<Post>] {
        [.presence(\.title), .presence(\.body), .presence(\.slug), .unique(\.slug)]
    }
}

extension Post {
    /// A post with every field empty or nil: the new form's starting point.
    /// Rails analogue: `Post.new`.
    init() {
        let now = Date()
        self.init(
            id: ObjectID(), title: "", body: "", publishedAt: nil, slug: "", createdAt: now, updatedAt: now)
    }
}
