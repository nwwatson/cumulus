import CumulusCore
import Foundation
import MongoKitten

/// A persistable document — what `@Model("collection")` conforms a struct
/// to. Rails analogue: `ActiveRecord::Base` (ADR 0013).
///
/// Write `@Model` rather than conforming by hand: it generates the Codable
/// (declared defaults apply to keys a stored document lacks; a `nil`
/// optional is encoded as an absent key, as synthesized Codable does), the
/// `id` → `"_id"` rename, `fieldPath(_:)`, and `stampTimestamps(at:creating:)`
/// when the struct declares `createdAt` or `updatedAt`, and an empty
/// `readonlyFields` when the struct body declares none. `indexes` and
/// `validations` are the struct's own to declare; both default to none. So
/// are the write hooks `beforeValidation(_:)`, `beforeSave(_:)` and
/// `beforeCreate(_:)`, which default to doing nothing (ADR 0026 §5).
public protocol Model: Codable, Sendable {
    /// Collection name; defaults to the pluralized, lowercased type name.
    static var collection: String { get }

    /// The document's `_id`. `@Model` satisfies this with the struct's own
    /// `var id: ObjectID` (it refuses a struct without one), so the
    /// requirement only names the convention ADR 0013 already states; it is
    /// what `Array<M>.byID()` keys on.
    var id: ObjectID { get }

    /// The BSON path of a stored property (`\.id` → `"_id"`,
    /// `\.typography.headingFont` → `"typography.headingFont"`), or `nil`
    /// when `keyPath` is not one — a computed property, an array element, or
    /// a path through an optional (ADR 0013 §2).
    static func fieldPath(_ keyPath: PartialKeyPath<Self>) -> FieldPath?

    /// The indexes this model's collection should have, as an array
    /// literal of its own KeyPaths; defaults to none.
    ///
    /// ```swift
    /// static var indexes: [Index<Post>] {
    ///     [Index(\.slug, unique: true), Index(\.status, \.publishedAt)]
    /// }
    /// ```
    ///
    /// Rails analogue: `add_index :posts, :slug, unique: true` in a
    /// migration. The divergence (ADR 0013 §8): the declaration lives on
    /// the model and `cumulus db prepare` diffs it against the live
    /// collection by index name, creating what is missing — there is no
    /// ordered migration file. Declaring an index creates nothing at boot;
    /// register the model in `app.cumulus.models` and run `db prepare`.
    static var indexes: [Index<Self>] { get }

    /// The rules `create(on:)` and `save(on:)` check before they write, as an
    /// array literal over the model's own KeyPaths; defaults to none.
    ///
    /// ```swift
    /// static var validations: [ValidationRule<Post>] {
    ///     [.presence(\.title), .length(\.metaDescription, max: 160), .unique(\.slug)]
    /// }
    /// ```
    ///
    /// Every rule runs, in order; if any fails, the write throws
    /// ``ValidationFailed`` with all of their messages. `insert` never runs
    /// them. Rails analogue: `validates :title, presence: true`. The
    /// divergence (ADR 0026 §4): an array of values checked by the compiler,
    /// not class macros run at load.
    static var validations: [ValidationRule<Self>] { get }

    /// The fields `save(on:)` never writes; it leaves each as stored, so a
    /// conditional `updateAll` that claims one cannot be undone by a save
    /// of a copy read before the claim. `@Model` supplies an empty list when
    /// the struct body declares none.
    ///
    /// ```swift
    /// static var readonlyFields: [PartialKeyPath<Post>] { [\.subscribersNotifiedAt] }
    /// ```
    ///
    /// It counts only when declared in the struct body, with exactly this
    /// annotation (`[PartialKeyPath<Self>]` too); any other spelling there is
    /// a `@Model` error (ADR 0062). In the model's own module, an extension
    /// that declares it, static or instance, is a redeclaration error. Known
    /// limits: an extension in another module, and a default in a protocol
    /// extension or a constrained extension, compile and are silently
    /// unused. `create(on:)` and `insert(on:)` still write them, and
    /// `updateAll` writes whatever it names. After a save the value on `self`
    /// is what it carried, not what is stored.
    ///
    /// Every `Attachment?` field must be listed, so a stale save cannot
    /// write back an image an upload has purged; `attach` writes it instead
    /// (ADR 0094). Each KeyPath must name a stored field other than `id`,
    /// at the top level or inside an `@Embedded` value
    /// (`\.email.headerLogo`), and none may lie inside another. An unlisted
    /// `Attachment?` or any other KeyPath stops the app
    /// when the model is registered in `app.cumulus.models`, `db prepare`
    /// reports it as an error, and a `save` of a model that is not registered
    /// throws (ADR 0112). At boot a debug build prints the message, a release
    /// build stops without it (ADR 0021). Rails analogue:
    /// `attr_readonly :subscribers_notified_at`. The divergence (ADR 0061,
    /// ADR 0062): assigning the field is not an error, and the list is
    /// KeyPaths checked by the compiler and at boot rather than symbols.
    static var readonlyFields: [PartialKeyPath<Self>] { get }

    /// Every KeyPath `fieldPath(_:)` resolves, an `@Embedded` value's own
    /// included. `@Model` generates it; the check that every `Attachment?`
    /// is in `readonlyFields` walks it (ADR 0094 §1).
    static var fieldKeyPaths: [PartialKeyPath<Self>] { get }

    /// The declared defaults, by the key each stands in for when a stored
    /// document lacks it; `pluck` reads them, so a missing key gives what a
    /// whole read gives (ADR 0102 §2). `@Model` generates it.
    static var fieldDefaults: [FieldDefault<Self>] { get }

    /// Sets `createdAt` (only when `creating`) and `updatedAt` to `now`;
    /// called by `create(on:)` and `save(on:)` just before they write, never
    /// by `insert` (ADR 0026 §8). Defaults to doing nothing.
    ///
    /// `@Model` implements it for whichever of `var createdAt: Date` and
    /// `var updatedAt: Date` the struct declares, each on its own; a `let`
    /// or a `Date?` property of either name is left alone. Rails analogue:
    /// `ActiveRecord::Timestamp`, which stamps each of `created_at` and
    /// `updated_at` it finds. The divergence: the columns are found by the
    /// macro at compile time, not by reflection at runtime.
    mutating func stampTimestamps(at now: Date, creating: Bool)

    /// Runs first in `create(on:)` and `save(on:)`, before `validations`, so
    /// the rules check what it sets; defaults to doing nothing (ADR 0026 §5).
    ///
    /// ```swift
    /// mutating func beforeValidation(_ write: WriteContext) async throws {
    ///     if slug.allSatisfy(\.isWhitespace), !title.allSatisfy(\.isWhitespace) {
    ///         slug = try await Slug.unique(from: title, for: self, on: write.db)  // app code
    ///     }
    /// }
    /// ```
    ///
    /// Rails analogue: `before_validation :generate_slug`. The divergence:
    /// one method per phase, not a list of callbacks — a model with two
    /// steps calls them in order from here, and a model that wants Rails'
    /// `on: :create` branches on `write.operation`. There is no `if:`; the
    /// method returns early instead. Spell it exactly as above: a misspelt
    /// name or label compiles and never runs, because the default satisfies
    /// the requirement. A plain `mutating func` without `async` or `throws`
    /// satisfies it too.
    ///
    /// What it changes stays on the value whatever happens next, including
    /// a ``ValidationFailed``. If it throws, nothing is validated or written
    /// and the error propagates unchanged. It can write to the database
    /// through `write.db`; that write is not undone if this write then fails.
    mutating func beforeValidation(_ write: WriteContext) async throws

    /// Runs in `create(on:)` and `save(on:)` once `validations` pass, before
    /// `beforeCreate(_:)` and the write; defaults to doing nothing (ADR 0026
    /// §5).
    ///
    /// ```swift
    /// mutating func beforeSave(_ write: WriteContext) async throws {
    ///     readingTimeMinutes = max(Int((Double(wordCount) / 238).rounded(.up)), 1)
    /// }
    /// ```
    ///
    /// Rails analogue: `before_save`. The divergence: one method, not a list
    /// of callbacks, and no `throw :abort` — throwing any error aborts. What
    /// it sets is not validated. What it changes stays on the value; if it
    /// throws, nothing is written and the error propagates unchanged.
    mutating func beforeSave(_ write: WriteContext) async throws

    /// Runs in `create(on:)` only, after `beforeSave(_:)` and just before the
    /// value is stamped and written; `save(on:)` never calls it. Defaults to
    /// doing nothing (ADR 0026 §5).
    ///
    /// ```swift
    /// mutating func beforeCreate(_ write: WriteContext) async throws {
    ///     if expiresAt == nil { expiresAt = write.now.addingTimeInterval(14 * 24 * 60 * 60) }
    /// }
    /// ```
    ///
    /// Rails analogue: `before_create`. The divergence: one method, not a
    /// list of callbacks; `write.now` is the instant the write will stamp
    /// into `createdAt`, so the timestamps are not yet set when it runs.
    /// What it sets is not validated. What it changes stays on the value; if
    /// it throws, nothing is written and the error propagates unchanged.
    mutating func beforeCreate(_ write: WriteContext) async throws
}

extension Model {
    public static var collection: String {
        Inflector.pluralize(String(describing: Self.self).lowercased())
    }

    public static var indexes: [Index<Self>] { [] }

    public static var validations: [ValidationRule<Self>] { [] }

    public mutating func stampTimestamps(at now: Date, creating: Bool) {}

    public mutating func beforeValidation(_ write: WriteContext) async throws {}

    public mutating func beforeSave(_ write: WriteContext) async throws {}

    public mutating func beforeCreate(_ write: WriteContext) async throws {}
}
