import CumulusData

// guide:begin model
@Model("posts")
struct Post {
    var id: ObjectID
    var title: String
    var slug: String
    var featured: Bool = false

    static var indexes: [Index<Post>] { [Index(\.slug, unique: true)] }
    static var validations: [ValidationRule<Post>] { [.presence(\.title)] }
}
// guide:end model
