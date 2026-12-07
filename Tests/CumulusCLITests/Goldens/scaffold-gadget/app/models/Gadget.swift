import CumulusData
import Foundation

/// A gadget. Rails analogue: `app/models/gadget.rb`, from
/// `bin/rails generate model`.
@Model("gadgets")
struct Gadget: Equatable {
    var id: ObjectID
    var name: String
    var createdAt: Date
    var updatedAt: Date

    static var validations: [ValidationRule<Gadget>] { [.presence(\.name)] }
}

extension Gadget {
    /// A gadget with every field empty or nil: the new form's starting point.
    /// Rails analogue: `Gadget.new`.
    init() {
        let now = Date()
        self.init(id: ObjectID(), name: "", createdAt: now, updatedAt: now)
    }
}
