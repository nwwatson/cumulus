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
    var createdAt: Date
    var updatedAt: Date

    static var validations: [ValidationRule<Post>] { [.presence(\.title), .presence(\.body)] }
}

extension Post {
    /// A post with every field empty or nil: the new form's starting point.
    /// Rails analogue: `Post.new`.
    init() {
        let now = Date()
        self.init(id: ObjectID(), title: "", body: "", publishedAt: nil, createdAt: now, updatedAt: now)
    }
}
