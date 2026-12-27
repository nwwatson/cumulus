/// One of the seven actions a ``Resources`` can serve, as
/// ``Resources/before(_:except:)`` and ``Resources/before(_:only:)`` name
/// them.
///
/// Rails analogue: the symbols in `before_action …, except: %i[index show]`.
public enum ResourceAction: String, Sendable, Hashable, CaseIterable {
    case index
    case new
    case create
    case show
    case edit
    case update
    case destroy
}

/// A filter and the actions it runs before.
struct ActionFilter: Sendable {
    let filter: any BeforeFilter
    let actions: Set<ResourceAction>
}
