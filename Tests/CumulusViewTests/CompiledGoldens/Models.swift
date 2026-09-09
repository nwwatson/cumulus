/// The types the copied golden templates reference.
///
/// The compiled corpus proves that what codegen emits is *buildable* Swift —
/// under Swift 6 strict concurrency, where `Template: Sendable` makes a
/// non-`Sendable` prop a build error — so these stand in for the app models a
/// real view would be given, and nothing more. They are the smallest set the
/// copied fixtures name.
struct Post: Sendable {
    var title: String
    var isVisible: Bool = true
}

struct User: Sendable {
    var name: String
}

enum Status: Sendable {
    case published
    case draft
    case archived
}
