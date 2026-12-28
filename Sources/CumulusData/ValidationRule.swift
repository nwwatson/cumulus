import MongoKitten

/// One rule a model must satisfy before `create(on:)` or `save(on:)` writes
/// it, declared in `static var validations` (ADR 0026 §4, ADR 0030).
///
/// ```swift
/// static var validations: [ValidationRule<Post>] {
///     [
///         .presence(\.title),
///         .length(\.metaDescription, max: 160),
///         .presence(\.slug),
///         .format(\.slug, Slug.format, message: "must be URL-safe"),
///         .unique(\.slug),
///     ]
/// }
/// ```
///
/// Rails analogue: one `validates` line. The divergence: a field is a KeyPath
/// of the model, so a misspelt or foreign field does not compile; several
/// rules for one field are listed one after another; and there is no `if:` —
/// a conditional rule is a ``custom(_:)`` that returns early.
///
/// A blank string is `nil`, empty, or only whitespace, for every rule here
/// (ADR 0030 §3). With a rule on a KeyPath that is not a stored field, or on an
/// ``EncryptedString``, `create` and `save` throw ``UnqueryableField`` and write
/// nothing (ADR 0112).
public struct ValidationRule<M: Model>: Sendable {
    /// Which factory built the rule.
    enum Kind: Sendable {
        case presence, length, format, unique, custom
    }

    typealias Check = @Sendable (M, inout ValidationErrors<M>, WriteContext) async throws -> Void

    let kind: Kind
    /// The field the rule reports on; `nil` for a custom rule.
    let field: FieldPath?
    /// What the rule says when it fails; `nil` for a custom rule.
    let message: String?
    /// The rule on its own, when it needs neither a database nor a write.
    let passes: (@Sendable (M) -> Bool)?
    let check: Check

    /// A rule that reads only the model.
    private init(
        _ kind: Kind, _ keyPath: PartialKeyPath<M>, message: String,
        passes: @escaping @Sendable (M) -> Bool
    ) {
        self.kind = kind
        self.message = message
        do {
            let field = FieldPath(try Condition<M>.queryPath(keyPath))
            self.field = field
            self.passes = passes
            self.check = { model, errors, _ in
                if !passes(model) { errors.add(field: field, message) }
            }
        } catch {
            // A field that cannot have a rule: every write throws why.
            self.field = nil
            self.passes = nil
            self.check = { _, _, _ in throw error }
        }
    }

    /// A rule that needs the write.
    private init(_ kind: Kind, field: FieldPath?, message: String?, check: @escaping Check) {
        self.kind = kind
        self.field = field
        self.message = message
        self.passes = nil
        self.check = check
    }

    /// `nil`, empty or only whitespace.
    private static func isBlank(_ string: String?) -> Bool {
        string?.allSatisfy(\.isWhitespace) ?? true
    }

    private static func characters(_ count: Int) -> String {
        count == 1 ? "1 character" : "\(count) characters"
    }
}

// MARK: - Presence

extension ValidationRule {
    /// The string is not blank. Rails analogue: `validates :title, presence:
    /// true`.
    public static func presence(
        _ keyPath: KeyPath<M, String> & Sendable, message: String = "can't be blank"
    ) -> ValidationRule {
        ValidationRule(.presence, keyPath, message: message) { !isBlank($0[keyPath: keyPath]) }
    }

    /// The optional string is present and not blank. Rails analogue:
    /// `validates :subtitle, presence: true`.
    public static func presence(
        _ keyPath: KeyPath<M, String?> & Sendable, message: String = "can't be blank"
    ) -> ValidationRule {
        ValidationRule(.presence, keyPath, message: message) { !isBlank($0[keyPath: keyPath]) }
    }

    /// The optional value is not `nil`. Rails analogue: `validates
    /// :published_at, presence: true`.
    public static func presence<V>(
        _ keyPath: KeyPath<M, V?> & Sendable, message: String = "can't be blank"
    ) -> ValidationRule {
        ValidationRule(.presence, keyPath, message: message) { $0[keyPath: keyPath] != nil }
    }

    /// The array is not empty. Rails analogue: `validates :tags, presence:
    /// true`.
    public static func presence<E>(
        _ keyPath: KeyPath<M, [E]> & Sendable, message: String = "can't be blank"
    ) -> ValidationRule {
        ValidationRule(.presence, keyPath, message: message) { !$0[keyPath: keyPath].isEmpty }
    }
}

// MARK: - Length

extension ValidationRule {
    /// The string has at most `max` characters; a blank one passes. The
    /// default message is "is too long (maximum is 160 characters)". Rails
    /// analogue: `validates :title, length: { maximum: 160 }, allow_blank:
    /// true`. The divergence: a Swift `Character` is what a reader sees as
    /// one, so a family emoji counts 1 where Ruby counts 7 (ADR 0030 §7).
    public static func length(
        _ keyPath: KeyPath<M, String> & Sendable, max: Int, message: String? = nil
    ) -> ValidationRule {
        ValidationRule(.length, keyPath, message: message ?? tooLong(max)) {
            isAtMost(max, $0[keyPath: keyPath])
        }
    }

    /// The optional string has at most `max` characters; `nil` and a blank
    /// one pass. Rails analogue: `validates :meta_description, length: {
    /// maximum: 160 }, allow_blank: true`.
    public static func length(
        _ keyPath: KeyPath<M, String?> & Sendable, max: Int, message: String? = nil
    ) -> ValidationRule {
        ValidationRule(.length, keyPath, message: message ?? tooLong(max)) {
            isAtMost(max, $0[keyPath: keyPath])
        }
    }

    /// The string has at least `min` characters; a blank one passes, so list
    /// ``presence(_:message:)`` too for a required field. The default message
    /// is "is too short (minimum is 12 characters)". Rails analogue:
    /// `validates :title, length: { minimum: 12 }, allow_blank: true`.
    public static func length(
        _ keyPath: KeyPath<M, String> & Sendable, min: Int, message: String? = nil
    ) -> ValidationRule {
        ValidationRule(.length, keyPath, message: message ?? tooShort(min)) {
            isAtLeast(min, $0[keyPath: keyPath])
        }
    }

    /// The optional string has at least `min` characters; `nil` and a blank
    /// one pass. Rails analogue: `validates :subtitle, length: { minimum: 12
    /// }, allow_blank: true`.
    public static func length(
        _ keyPath: KeyPath<M, String?> & Sendable, min: Int, message: String? = nil
    ) -> ValidationRule {
        ValidationRule(.length, keyPath, message: message ?? tooShort(min)) {
            isAtLeast(min, $0[keyPath: keyPath])
        }
    }

    private static func tooLong(_ max: Int) -> String {
        "is too long (maximum is \(characters(max)))"
    }

    private static func tooShort(_ min: Int) -> String {
        "is too short (minimum is \(characters(min)))"
    }

    private static func isAtMost(_ max: Int, _ string: String?) -> Bool {
        guard let string, !isBlank(string) else { return true }
        return string.count <= max
    }

    private static func isAtLeast(_ min: Int, _ string: String?) -> Bool {
        guard let string, !isBlank(string) else { return true }
        return string.count >= min
    }
}

// MARK: - Format

extension ValidationRule {
    /// The whole string matches `regex`; a blank one passes. Rails analogue:
    /// `validates :slug, format: { with: SLUG_FORMAT }, allow_blank: true`.
    ///
    /// ```swift
    /// enum Slug {
    ///     static var format: Regex<Substring> { /[a-z0-9]+(?:-[a-z0-9]+)*/ }
    /// }
    /// ```
    ///
    /// Two divergences. The match is always of the whole string, so `\A` and
    /// `\z` are not needed. And a shared pattern is a **computed** static:
    /// `Regex` is not `Sendable`, so Swift refuses `static let format = /…/`,
    /// and the rule takes the expression unevaluated and builds the regex at
    /// each check (ADR 0030 §2). A literal works in place; passing a local
    /// regex variable does not compile.
    public static func format<Output>(
        _ keyPath: KeyPath<M, String> & Sendable,
        _ regex: @autoclosure @escaping @Sendable () -> Regex<Output>, message: String = "is invalid"
    ) -> ValidationRule {
        ValidationRule(.format, keyPath, message: message) { matches($0[keyPath: keyPath], regex) }
    }

    /// The whole optional string matches `regex`; `nil` and a blank one pass.
    /// Rails analogue: `validates :handle, format: { with: … }, allow_blank:
    /// true`. `regex` is a literal or a computed static, as on the
    /// non-optional overload.
    public static func format<Output>(
        _ keyPath: KeyPath<M, String?> & Sendable,
        _ regex: @autoclosure @escaping @Sendable () -> Regex<Output>, message: String = "is invalid"
    ) -> ValidationRule {
        ValidationRule(.format, keyPath, message: message) { matches($0[keyPath: keyPath], regex) }
    }

    private static func matches<Output>(_ string: String?, _ regex: () -> Regex<Output>) -> Bool {
        guard let string, !isBlank(string) else { return true }
        return string.wholeMatch(of: regex()) != nil
    }
}

// MARK: - Unique

extension ValidationRule {
    /// No other document in the collection has the same value; the model's
    /// own `_id` is excluded, so an unchanged document saves. Rails analogue:
    /// `validates :slug, uniqueness: true`.
    ///
    /// Two writers can both pass this query, so declare the unique index too
    /// (`Index(\.slug, unique: true)`): its refusal becomes this same error
    /// (ADR 0026 §6).
    public static func unique<V: Encodable & Sendable>(
        _ keyPath: KeyPath<M, V> & Sendable, message: String = "has already been taken"
    ) -> ValidationRule {
        unique(keyPath, message) { $0[keyPath: keyPath] }
    }

    /// No other document holds the same value; `nil` is not checked, so the
    /// unique index decides — a sparse one admits any number of documents
    /// without the field, a plain one refuses the second, and that refusal
    /// becomes this same error. Rails analogue: `validates :handle,
    /// uniqueness: { allow_nil: true }`, the only form here (ADR 0030 §4).
    public static func unique<V: Encodable & Sendable>(
        _ keyPath: KeyPath<M, V?> & Sendable, message: String = "has already been taken"
    ) -> ValidationRule {
        unique(keyPath, message) { $0[keyPath: keyPath] }
    }

    /// No other document holds the same string, compared ignoring case when
    /// `caseSensitive` is `false`: "VIP" and "vip" collide, and each keeps
    /// the case it was stored in. Rails analogue: `validates :name,
    /// uniqueness: { case_sensitive: false }` (ADR 0056 §2).
    ///
    /// ```swift
    /// static var indexes: [Index<SubscriberLabel>] {
    ///     [Index(\.name, unique: true, caseInsensitive: true)]
    /// }
    /// static var validations: [ValidationRule<SubscriberLabel>] {
    ///     [.presence(\.name), .unique(\.name, caseSensitive: false)]
    /// }
    /// ```
    ///
    /// The check is sent with the collation of
    /// `Index(…, caseInsensitive: true)` (`{locale: "en", strength: 2}`:
    /// case ignored, accents not), so it uses that index and agrees with it.
    /// Declare the index too: two writers can both pass this check, and the
    /// index's refusal becomes this same error on this field (ADR 0026 §6).
    /// `caseSensitive: true` is `.unique(_:message:)`.
    public static func unique(
        _ keyPath: KeyPath<M, String> & Sendable, caseSensitive: Bool,
        message: String = "has already been taken"
    ) -> ValidationRule {
        unique(keyPath, message, caseSensitive: caseSensitive) {
            $0[keyPath: keyPath]
        }
    }

    /// `unique(_:caseSensitive:message:)` on an optional field; `nil` is not
    /// checked, as in `unique(_:message:)` on an optional.
    public static func unique(
        _ keyPath: KeyPath<M, String?> & Sendable, caseSensitive: Bool,
        message: String = "has already been taken"
    ) -> ValidationRule {
        unique(keyPath, message, caseSensitive: caseSensitive) {
            $0[keyPath: keyPath]
        }
    }

    private static func unique<V: Encodable & Sendable>(
        _ keyPath: PartialKeyPath<M>, _ message: String, caseSensitive: Bool = true,
        value: @escaping @Sendable (M) -> V?
    ) -> ValidationRule {
        let field: FieldPath
        do {
            field = FieldPath(try Condition<M>.queryPath(keyPath))
        } catch {
            return ValidationRule(.unique, field: nil, message: message) { _, _, _ in throw error }
        }
        return ValidationRule(.unique, field: field, message: message) { model, errors, write in
            guard let value = value(model) else { return }
            // Nothing resolves `\.id` through the `Model.id` requirement, so
            // the `_id` fragment is appended raw, as `firstOrInsert` does.
            var others = Query<M>()
            others.conditions.append([field.string: try Condition<M>.bson(value, at: field.string)])
            others.conditions.append(["_id": ["$ne": model.id] as Document])
            let taken: Bool
            if caseSensitive {
                taken = try await others.exists(on: write.db)
            } else {
                let filter = others.filter
                taken = try await write.db.run { mongo in
                    let cursor = mongo[M.collection].find(filter).limit(1).project(["_id": 1])
                    cursor.command.collation = IndexPreparer.caseInsensitiveCollation
                    return try await cursor.firstResult() != nil
                }
            }
            if taken { errors.add(field: field, message) }
        }
    }
}

// MARK: - Custom

extension ValidationRule {
    /// A rule of the app's own: it passes when it adds nothing to `errors`.
    ///
    /// ```swift
    /// .custom { user, errors, write in
    ///     if user.email.hasSuffix("@example.com") { errors.add(\.email, "must be a real address") }
    /// }
    /// ```
    ///
    /// Rails analogue: `validate :password_complexity`. The divergence: the
    /// model, its errors and the write are arguments (ADR 0030 §5), and the
    /// rule is `async`, so it can query `write.db`. An error it throws stops
    /// the write and propagates unchanged.
    public static func custom(
        _ body: @escaping @Sendable (M, inout ValidationErrors<M>, WriteContext) async throws -> Void
    ) -> ValidationRule {
        ValidationRule(.custom, field: nil, message: nil, check: body)
    }
}

// MARK: - Running

extension Model {
    /// What every rule says about this model, in declaration order. A failing
    /// rule does not stop the ones after it, as in Rails.
    func validationErrors(_ write: WriteContext) async throws -> ValidationErrors<Self> {
        var errors = ValidationErrors<Self>()
        for rule in Self.validations {
            try await rule.check(self, &errors, write)
        }
        // An error that has no field to go on must not pass as no error.
        if let problem = errors.problem { throw problem }
        return errors
    }
}
