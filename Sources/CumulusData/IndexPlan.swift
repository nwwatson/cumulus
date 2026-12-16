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

/// A text index's settings (ADR 0016 §2), on both sides of the diff: the
/// declared ones from `Index.text`, the live ones decoded from
/// `listIndexes`.
package struct TextIndexSettings: Hashable, Sendable {
    /// The indexed fields — declaration order on the declared side; the
    /// order the server lists `weights` (alphabetical) on the live side.
    package var fields: [String]
    /// Every indexed field's weight.
    package var weights: [String: Int]
    package var defaultLanguage: String
    package var languageOverride: String

    /// The key document the server lists for every text index,
    /// `{ _fts: "text", _ftsx: 1 }` (probed, MongoDB 8.0; `"text"` reads as
    /// order 0). Both the declared and the live side carry it, so #106's
    /// same-keys-other-name branch of `IndexPlan.diff` covers a plain or
    /// wildcard live text index under another name (code 85 from the
    /// server); its text-and-text clause covers a compound one, whose extra
    /// keys never compare equal (code 67).
    package static let keys: [IndexKey] = [
        IndexKey(path: "_fts", order: 0), IndexKey(path: "_ftsx", order: 1),
    ]

    package init(fields: [String], weights: [String: Int], defaultLanguage: String, languageOverride: String)
    {
        self.fields = fields
        self.weights = weights
        self.defaultLanguage = defaultLanguage
        self.languageOverride = languageOverride
    }

    /// Whether `other` is the same text index: same weights, language and
    /// override. Not `fields`: their order lives in the name, and the live
    /// side lists them alphabetically.
    package func matches(_ other: TextIndexSettings) -> Bool {
        weights == other.weights && defaultLanguage == other.defaultLanguage
            && languageOverride == other.languageOverride
    }

    /// `text { bodyPlain: 1, subtitle: 5, title: 10 } in english`, weights
    /// sorted by path, then ` overridden by <field>` when the language
    /// override is not Mongo's default `language`.
    package var definition: String {
        var text =
            "text { "
            + weights.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
            + " } in \(defaultLanguage)"
        if languageOverride != "language" { text += " overridden by \(languageOverride)" }
        return text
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
    /// Whether the index carries the collation `{locale: "en", strength:
    /// 2}` (ADR 0056 §1).
    package var caseInsensitive: Bool
    /// The text settings of a text index; `nil` for an ascending one.
    package var text: TextIndexSettings?
    /// The TTL in seconds of an `Index.expiring` declaration, sent on
    /// create; `nil` for every other index (ADR 0070 decision 6).
    package var expireAfterSeconds: Int?

    package init(
        collection: String, name: String, keys: [IndexKey], unique: Bool, sparse: Bool,
        caseInsensitive: Bool = false, text: TextIndexSettings? = nil, expireAfterSeconds: Int? = nil
    ) {
        self.collection = collection
        self.name = name
        self.keys = keys
        self.unique = unique
        self.sparse = sparse
        self.caseInsensitive = caseInsensitive
        self.text = text
        self.expireAfterSeconds = expireAfterSeconds
    }

    /// `{ status: 1, publishedAt: 1 } unique sparse`,
    /// `text { body: 1, title: 10 } in english`, or
    /// `{ expiresAt: 1 } expires after 0s`.
    package var definition: String {
        indexDefinition(
            keys: keys, unique: unique, sparse: sparse, caseInsensitive: caseInsensitive, options: [],
            text: text, expireAfterSeconds: expireAfterSeconds)
    }

    /// Whether `--force` can prove this index against the data before
    /// dropping the one it replaces (#258): build it under
    /// `IndexPlan.proofName(for:)` with a match-everything partial filter.
    /// Not a sparse index — the server refuses `sparse` with a partial
    /// filter (code 67), and an `$exists` filter is stricter than sparse
    /// for a dotted path through an array of subdocuments — and not a text
    /// index, as a collection holds one (code 67 for a second). Probed
    /// against MongoDB 8.2.6.
    package var isProvable: Bool {
        text == nil && !sparse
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
    /// Whether the listed collation is exactly the one `caseInsensitive`
    /// declares (ADR 0056 §1); any other collation is an option instead.
    package var caseInsensitive: Bool
    /// The sorted names of the listed keys outside `neutralKeys` — options
    /// a declaration cannot express (`partialFilterExpression`,
    /// `expireAfterSeconds`, `collation`, `hidden`, geo settings; a text
    /// index's own settings are read into `text` instead).
    /// Names only: their values are never compared or printed.
    package var options: [String]
    /// The decoded settings of a text index (one whose key holds `_fts`);
    /// `nil` otherwise.
    package var text: TextIndexSettings?
    /// The listed `expireAfterSeconds`, or `nil`. The name also stays in
    /// ``options``, so an undeclared TTL index is reported and printed as
    /// before; ``matches(_:)`` excuses it only when a declaration names the
    /// same value (ADR 0070 decision 6).
    package var expireAfterSeconds: Int?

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
        collection: String, name: String, keys: [IndexKey], unique: Bool, sparse: Bool,
        caseInsensitive: Bool = false, options: [String] = [],
        text: TextIndexSettings? = nil, expireAfterSeconds: Int? = nil
    ) {
        self.collection = collection
        self.name = name
        self.keys = keys
        self.unique = unique
        self.sparse = sparse
        self.caseInsensitive = caseInsensitive
        self.options = options
        self.text = text
        self.expireAfterSeconds = expireAfterSeconds
    }

    /// `{ legacy: 1 }`, as `IndexSpecification.definition`, then
    /// ` with <option>, …` when the index carries options.
    package var definition: String {
        indexDefinition(
            keys: keys, unique: unique, sparse: sparse, caseInsensitive: caseInsensitive, options: options,
            text: text)
    }

    /// Whether this live index is exactly `declared`: same keys in the same
    /// order, same options, nothing a declaration cannot express, and —
    /// for a text index — the same weights, language and override. A TTL
    /// counts as expressed only when `declared` names the same number of
    /// seconds.
    package func matches(_ declared: IndexSpecification) -> Bool {
        let sameText: Bool
        switch (text, declared.text) {
        case (nil, nil): sameText = true
        case (let live?, let declared?): sameText = live.matches(declared)
        default: sameText = false
        }
        let declaredTTL =
            declared.expireAfterSeconds != nil && declared.expireAfterSeconds == expireAfterSeconds
        let unexpressed = options.filter { !(declaredTTL && $0 == "expireAfterSeconds") }
        return keys == declared.keys && unique == declared.unique && sparse == declared.sparse
            && caseInsensitive == declared.caseInsensitive
            && expireAfterSeconds == declared.expireAfterSeconds
            && unexpressed.isEmpty && sameText
    }
}

/// The key braces — or, for a text index, its text form in their place
/// (the `_fts`/`_ftsx` keys are not printed for a plain or wildcard one) —
/// then the flags, a declared TTL and options. A compound text index, whose
/// keys are more than `TextIndexSettings.keys`, prints its listed key
/// braces before the text form, so its other keys are not hidden. A live
/// index passes no TTL: its `expireAfterSeconds` is printed as an option.
private func indexDefinition(
    keys: [IndexKey], unique: Bool, sparse: Bool, caseInsensitive: Bool, options: [String],
    text settings: TextIndexSettings?, expireAfterSeconds: Int? = nil
) -> String {
    var text: String
    if let settings {
        text = settings.definition
        if keys != TextIndexSettings.keys {
            // A text index's `_fts` is the literal `"text"`, decoded as
            // order `0`, which is never printed.
            let listed = keys.map { $0.path == "_fts" ? "_fts: text" : "\($0.path): \($0.order)" }
            text = "{ " + listed.joined(separator: ", ") + " } " + text
        }
    } else {
        text = "{ " + keys.map { "\($0.path): \($0.order)" }.joined(separator: ", ") + " }"
    }
    if unique { text += " unique" }
    if sparse { text += " sparse" }
    if caseInsensitive { text += " case-insensitive" }
    if let expireAfterSeconds { text += " expires after \(expireAfterSeconds)s" }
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
    /// Same collection and name, different spec, or a second text index
    /// on the collection — one per offending declaration.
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
    /// under another name, or a second text index on the collection. The
    /// server refuses each shape (codes 85/86, or 67 for a compound text
    /// index), so it is reported before anything is sent.
    package struct Conflict: Hashable, Sendable {
        package var declared: IndexSpecification
        package var live: LiveIndex

        package init(declared: IndexSpecification, live: LiveIndex) {
            self.declared = declared
            self.live = live
        }
    }

    /// Two declarations on one collection the server cannot both hold:
    /// the same index name with different specs, or two text indexes.
    /// `first` is the earliest kept declaration in registration order,
    /// `second` the offending one. No flag resolves it: the fix is in the
    /// models.
    package struct DeclarationConflict: Hashable, Sendable {
        /// Why the two declarations cannot both stand.
        package enum Reason: Hashable, Sendable {
            /// One name, two specs.
            case differentSpec
            /// A second text index on the collection (ADR 0016 §2).
            case secondTextIndex
        }

        package var first: IndexDeclaration
        package var second: IndexDeclaration
        package var reason: Reason

        package init(first: IndexDeclaration, second: IndexDeclaration, reason: Reason = .differentSpec) {
            self.first = first
            self.second = second
            self.reason = reason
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
    /// `prune`, leftover proof indexes and the live side of each conflict
    /// under `force`.
    package var drops: [LiveIndex] = []
    /// Under `force`, the conflicts it resolves, in the order they are
    /// carried out: each one's live index is in `drops` and its declared
    /// index in `creates`. Empty otherwise. `IndexPreparer` replaces these
    /// through a proof index rather than dropping first (#258).
    ///
    /// Declaration order, except that when two declarations share one live
    /// index, the one declared under the live index's own name comes
    /// directly after the other. Created first, it would take that name,
    /// and if the other were then refused the dropped index could not be
    /// put back under it (#258 review, S1). `drops` and `creates` keep
    /// declaration order, so `--check` output is unchanged.
    ///
    /// No ordering resolves live indexes named after each other's keys
    /// (#269); `blockers(of:)` names, per replacement, the other
    /// replacements' live indexes `IndexPreparer` drops with it.
    package var replacements: [Conflict] = []

    /// The prefix of the temporary index `--force` builds to prove a
    /// declared index against the data before dropping the live one
    /// (#258).
    package static let proofPrefix = "cumulus_prepare_"

    /// `cumulus_prepare_<declared name>`.
    package static func proofName(for index: IndexSpecification) -> String {
        proofPrefix + index.name
    }

    /// Whether `name` is a proof index's — one a run killed midway left
    /// behind. Such an index is never the live side of a conflict; it is
    /// undeclared, and `force` drops it as `prune` does.
    package static func isProofName(_ name: String) -> Bool {
        name.hasPrefix(proofPrefix)
    }

    package init() {}

    /// Whether running the plan would change nothing. Undeclared indexes
    /// that are kept are not a pending change: a gate cannot fix them
    /// without `--prune`, so they must not block it.
    package var isEmpty: Bool {
        creates.isEmpty && conflicts.isEmpty && drops.isEmpty
    }

    /// The plan for one collection. `prune` moves undeclared indexes into
    /// `drops`; `force` moves leftover proof indexes into `drops` and
    /// resolves each conflict as a drop and a create, listed in
    /// `replacements`. Without either, nothing live is ever dropped.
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
            } else if let existing = live.first(where: { holdsKeys($0, of: index) }) {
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
            plan.drops += plan.undeclared.filter { isProofName($0.name) }
            plan.undeclared.removeAll { isProofName($0.name) }
            let (resolvable, kept) = (
                plan.conflicts.filter { $0.live.name != idIndexName },
                plan.conflicts.filter { $0.live.name == idIndexName }
            )
            for live in resolvable.map(\.live) where !plan.drops.contains(live) {
                plan.drops.append(live)
            }
            plan.creates += resolvable.map(\.declared)
            plan.replacements = replacementOrder(resolvable)
            plan.conflicts = kept
        }
        return plan
    }

    /// Whether `live` holds `index`'s keys under another name, so the
    /// server refuses to create `index` beside it. A collection holds one
    /// text index (ADR 0016 §2), so any live text index — plain, wildcard
    /// or compound, whose extra keys never compare equal — holds a declared
    /// text index's keys; the server refuses the create with 85 or 67. A
    /// proof index's partial filter sets it apart from the declared index,
    /// so it never holds the keys (#258).
    private static func holdsKeys(_ live: LiveIndex, of index: IndexSpecification) -> Bool {
        !isProofName(live.name) && (live.keys == index.keys || (live.text != nil && index.text != nil))
    }

    /// The live indexes of the other `replacements` that hold
    /// `replacement`'s declared keys, distinct, in `replacements` order —
    /// what `IndexPreparer` drops beside `replacement.live` before creating
    /// the declared index (#269). With live `a_1 { b: 1 }` and
    /// `b_1 { a: 1 }` and declared `Index(\.a)` and `Index(\.b)`, the
    /// blocker of `a_1 { a: 1 }` is `b_1 { a: 1 }`, which would refuse it
    /// with code 85 while it stands; the blocker of `b_1 { b: 1 }` is
    /// `a_1 { b: 1 }`. Every blocker is dropped by this run regardless.
    ///
    /// `unique`, `sparse` and options are not compared: the server refuses
    /// a create beside a same-keys index whose signature is identical or
    /// differs only in a non-signature option (`expireAfterSeconds`), and
    /// accepts one beside another signature (`unique`), and the planner
    /// knows option names, not values (probed, MongoDB 8.3.17).
    package func blockers(of replacement: Conflict) -> [LiveIndex] {
        var blockers: [LiveIndex] = []
        for live in replacements.map(\.live)
        where live.name != replacement.live.name && !blockers.contains(live)
            && Self.holdsKeys(live, of: replacement.declared)
        {
            blockers.append(live)
        }
        return blockers
    }

    /// `conflicts` in declaration order, except that a by-name replacement
    /// — one whose declared name is its live index's — is moved to directly
    /// after the last other replacement sharing that live index. Created
    /// earlier, it would hold the live index's name, and a refused sibling
    /// could not put the dropped index back under it (#258 review, S1).
    private static func replacementOrder(_ conflicts: [Conflict]) -> [Conflict] {
        var ordered: [Conflict] = []
        var held: [String: [Conflict]] = [:]
        for (position, conflict) in conflicts.enumerated() {
            let liveName = conflict.live.name
            let siblingFollows = conflicts[(position + 1)...].contains { $0.live.name == liveName }
            if conflict.declared.name == liveName, siblingFollows {
                held[liveName, default: []].append(conflict)
                continue
            }
            ordered.append(conflict)
            if !siblingFollows, let waiting = held.removeValue(forKey: liveName) {
                ordered += waiting
            }
        }
        return ordered
    }

    /// Merges the declarations of every model on one collection, in order:
    /// an index identical to one already kept is dropped (the first
    /// declaration wins), and one with a kept index's collection and name
    /// but another spec is a conflict, not kept. Names are derived from
    /// keys, so "same keys, other name" cannot arise between declarations —
    /// only same name, other spec.
    ///
    /// Mongo allows one text index per collection (ADR 0016 §2), so a text
    /// declaration under another name than a kept text index on the same
    /// collection is a conflict too, and not kept. (Two text declarations
    /// of one name are identical — the name derives from the fields — and
    /// collapse like any duplicate.)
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
            } else if declaration.index.text != nil,
                let text = kept.first(where: {
                    $0.index.collection == declaration.index.collection && $0.index.text != nil
                })
            {
                conflicts.append(
                    DeclarationConflict(first: text, second: declaration, reason: .secondTextIndex))
            } else {
                kept.append(declaration)
            }
        }
        return MergedDeclarations(specifications: kept.map(\.index), conflicts: conflicts)
    }
}
