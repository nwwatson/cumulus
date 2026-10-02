// What `cumulus db prepare` compares and decides (#106, ADR 0013 §8): the
// declared and live index definitions, and the pure diff between them. No
// I/O here — `IndexPreparer` reads the live side and executes the plan.

/// One key of an index: a BSON path and its order. Always `1` (ascending)
/// for a declaration today; a live index may carry anything Mongo allows.
package struct IndexKey: Hashable, Sendable {
    package var path: String
    package var order: Int32

    package init(path: String, order: Int32) {
        self.path = path
        self.order = order
    }
}

/// A declared index with its model erased — what `Index<M>.specification`
/// produces and the planner compares.
package struct IndexSpecification: Hashable, Sendable {
    package var collection: String
    package var name: String
    package var keys: [IndexKey]
    package var unique: Bool
    package var sparse: Bool

    package init(collection: String, name: String, keys: [IndexKey], unique: Bool, sparse: Bool) {
        self.collection = collection
        self.name = name
        self.keys = keys
        self.unique = unique
        self.sparse = sparse
    }

    /// `{ status: 1, publishedAt: 1 } unique sparse`.
    package var definition: String {
        indexDefinition(keys: keys, unique: unique, sparse: sparse)
    }
}

/// An index as the server lists it. Mongo omits `unique`/`sparse` unless
/// they were sent, and keeps an explicit `false` when one was — both read
/// as `false` here, so neither shape is a phantom difference.
package struct LiveIndex: Hashable, Sendable {
    package var collection: String
    package var name: String
    package var keys: [IndexKey]
    package var unique: Bool
    package var sparse: Bool

    package init(collection: String, name: String, keys: [IndexKey], unique: Bool, sparse: Bool) {
        self.collection = collection
        self.name = name
        self.keys = keys
        self.unique = unique
        self.sparse = sparse
    }

    /// `{ legacy: 1 }`, as `IndexSpecification.definition`.
    package var definition: String {
        indexDefinition(keys: keys, unique: unique, sparse: sparse)
    }

    /// Whether this live index is exactly `declared`: same keys in the same
    /// order, same options.
    package func matches(_ declared: IndexSpecification) -> Bool {
        keys == declared.keys && unique == declared.unique && sparse == declared.sparse
    }
}

private func indexDefinition(keys: [IndexKey], unique: Bool, sparse: Bool) -> String {
    var text = "{ " + keys.map { "\($0.path): \($0.order)" }.joined(separator: ", ") + " }"
    if unique { text += " unique" }
    if sparse { text += " sparse" }
    return text
}

/// What `db prepare` will do to one collection: the pure diff of its
/// declared indexes against the live ones.
package struct IndexPlan: Hashable, Sendable {
    /// A declared index the live collection cannot simply gain: an index of
    /// the same name with other keys or options (Mongo's code 86), or one
    /// with the same keys under another name (code 85). The server refuses
    /// to create either, so it is reported before anything is sent.
    package struct Conflict: Hashable, Sendable {
        package var declared: IndexSpecification
        package var live: LiveIndex

        package init(declared: IndexSpecification, live: LiveIndex) {
            self.declared = declared
            self.live = live
        }
    }

    /// The server's own index on `_id`, which every collection has. The
    /// planner never reports it as undeclared and never drops it; a
    /// declaration over `_id` alone conflicts with it under every flag.
    package static let idIndexName = "_id_"

    /// Declared indexes to create, in declaration order.
    package var creates: [IndexSpecification] = []
    /// Conflicts left for a person to resolve (none under `force`, except
    /// one against `_id_`, which no flag drops).
    package var conflicts: [Conflict] = []
    /// Live indexes no declaration names, kept (none under `prune`).
    package var undeclared: [LiveIndex] = []
    /// Live indexes to drop before creating: the undeclared ones under
    /// `prune`, the live side of each conflict under `force`.
    package var drops: [LiveIndex] = []

    package init() {}

    /// Whether running the plan would change nothing. Undeclared indexes
    /// that are kept are not a pending change: a gate cannot fix them
    /// without `--prune`, so they must not block it.
    package var isEmpty: Bool {
        creates.isEmpty && conflicts.isEmpty && drops.isEmpty
    }

    /// The plan for one collection. `prune` moves undeclared indexes into
    /// `drops`; `force` resolves each conflict as a drop followed by a
    /// create. Without either, nothing live is ever dropped.
    package static func diff(
        declared: [IndexSpecification], live: [LiveIndex], prune: Bool, force: Bool
    ) -> IndexPlan {
        var plan = IndexPlan()
        var conflicted: Set<String> = []
        for index in declared {
            if let existing = live.first(where: { $0.name == index.name }) {
                if !existing.matches(index) {
                    plan.conflicts.append(Conflict(declared: index, live: existing))
                    conflicted.insert(existing.name)
                }
            } else if let existing = live.first(where: { $0.keys == index.keys }) {
                plan.conflicts.append(Conflict(declared: index, live: existing))
                conflicted.insert(existing.name)
            } else {
                plan.creates.append(index)
            }
        }

        let declaredNames = Set(declared.map(\.name))
        plan.undeclared = live.filter {
            $0.name != idIndexName && !declaredNames.contains($0.name) && !conflicted.contains($0.name)
        }
        if prune {
            plan.drops += plan.undeclared
            plan.undeclared = []
        }
        if force {
            let (resolvable, kept) = (
                plan.conflicts.filter { $0.live.name != idIndexName },
                plan.conflicts.filter { $0.live.name == idIndexName }
            )
            for live in resolvable.map(\.live) where !plan.drops.contains(live) {
                plan.drops.append(live)
            }
            plan.creates += resolvable.map(\.declared)
            plan.conflicts = kept
        }
        return plan
    }
}
