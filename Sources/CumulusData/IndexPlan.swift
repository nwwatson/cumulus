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
        indexDefinition(keys: keys, unique: unique, sparse: sparse, options: [])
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
    /// The sorted names of the listed keys outside `neutralKeys` — options
    /// a declaration cannot express (`partialFilterExpression`,
    /// `expireAfterSeconds`, `collation`, `hidden`, text or geo settings).
    /// Names only: their values are never compared or printed.
    package var options: [String]

    /// The listed keys that never make a live index differ from a
    /// declaration. `background` is among them because the server persists
    /// it (older servers and apps sent it) yet answers a plain create over
    /// it with "all indexes already exist" — probed against MongoDB 8.0.
    /// Every other listed key is one the server refuses to reconcile with a
    /// plain declaration (code 85 or 86), so it is a conflict.
    package static let neutralKeys: Set<String> = [
        "v", "key", "name", "ns", "unique", "sparse", "background",
    ]

    package init(
        collection: String, name: String, keys: [IndexKey], unique: Bool, sparse: Bool, options: [String] = []
    ) {
        self.collection = collection
        self.name = name
        self.keys = keys
        self.unique = unique
        self.sparse = sparse
        self.options = options
    }

    /// `{ legacy: 1 }`, as `IndexSpecification.definition`, then
    /// ` with <option>, …` when the index carries options.
    package var definition: String {
        indexDefinition(keys: keys, unique: unique, sparse: sparse, options: options)
    }

    /// Whether this live index is exactly `declared`: same keys in the same
    /// order, same options, and nothing a declaration cannot express.
    package func matches(_ declared: IndexSpecification) -> Bool {
        keys == declared.keys && unique == declared.unique && sparse == declared.sparse && options.isEmpty
    }
}

private func indexDefinition(keys: [IndexKey], unique: Bool, sparse: Bool, options: [String]) -> String {
    var text = "{ " + keys.map { "\($0.path): \($0.order)" }.joined(separator: ", ") + " }"
    if unique { text += " unique" }
    if sparse { text += " sparse" }
    if !options.isEmpty { text += " with " + options.joined(separator: ", ") }
    return text
}

/// One model's declaration of an index — what the merge of every model on
/// a collection keeps or rejects, with the model named for the report.
package struct IndexDeclaration: Hashable, Sendable {
    /// The declaring model's type name (`Note`).
    package var model: String
    package var index: IndexSpecification

    package init(model: String, index: IndexSpecification) {
        self.model = model
        self.index = index
    }
}

/// The declarations of every model on a collection, merged: what to plan,
/// and the declaration conflicts that stop the run before any write.
package struct MergedDeclarations: Hashable, Sendable {
    /// The distinct declared indexes, in declaration order.
    package var specifications: [IndexSpecification]
    /// Same collection and name, different spec — one per offending
    /// declaration.
    package var conflicts: [IndexPlan.DeclarationConflict]

    package init(specifications: [IndexSpecification], conflicts: [IndexPlan.DeclarationConflict]) {
        self.specifications = specifications
        self.conflicts = conflicts
    }
}

/// What `db prepare` will do to one collection: the pure diff of its
/// declared indexes against the live ones.
package struct IndexPlan: Hashable, Sendable {
    /// A declared index the live collection cannot simply gain: an index of
    /// the same name with other keys or options, or one with the same keys
    /// under another name. The server refuses either shape (codes 85/86),
    /// so it is reported before anything is sent.
    package struct Conflict: Hashable, Sendable {
        package var declared: IndexSpecification
        package var live: LiveIndex

        package init(declared: IndexSpecification, live: LiveIndex) {
            self.declared = declared
            self.live = live
        }
    }

    /// Two registered models declaring the same index name on one
    /// collection with different specs. `first` is the earliest
    /// declaration of that name in registration order, `second` the
    /// offending one. No flag resolves it: the fix is in the models.
    package struct DeclarationConflict: Hashable, Sendable {
        package var first: IndexDeclaration
        package var second: IndexDeclaration

        package init(first: IndexDeclaration, second: IndexDeclaration) {
            self.first = first
            self.second = second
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

    /// Merges the declarations of every model on one collection, in order:
    /// an index identical to one already kept is dropped (the first
    /// declaration wins), and one with a kept index's collection and name
    /// but another spec is a conflict, not kept. Names are derived from
    /// keys, so "same keys, other name" cannot arise between declarations —
    /// only same name, other spec.
    package static func merge(_ declarations: [IndexDeclaration]) -> MergedDeclarations {
        var kept: [IndexDeclaration] = []
        var conflicts: [DeclarationConflict] = []
        for declaration in declarations {
            if let first = kept.first(where: {
                $0.index.collection == declaration.index.collection && $0.index.name == declaration.index.name
            }) {
                if first.index != declaration.index {
                    conflicts.append(DeclarationConflict(first: first, second: declaration))
                }
            } else {
                kept.append(declaration)
            }
        }
        return MergedDeclarations(specifications: kept.map(\.index), conflicts: conflicts)
    }
}
