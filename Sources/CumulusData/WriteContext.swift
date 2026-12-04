import Foundation

/// What a write knows about itself: the database it targets, whether it
/// creates or updates, and the instant it stamps into `createdAt` and
/// `updatedAt` (ADR 0026 §5).
///
/// `create(on:)` and `save(on:)` build one per call and hand the same one to
/// every write hook (`beforeValidation(_:)`, `beforeSave(_:)`,
/// `beforeCreate(_:)`) and every custom rule. Rails analogue: none —
/// a Rails callback reads `self`, `new_record?` and `Time.current`; a Swift
/// value has no `new_record?`, so the operation travels with the write.
public struct WriteContext: Sendable {
    /// Which write is running.
    public enum Operation: Sendable {
        /// `create(on:)`: a new document is inserted.
        case create
        /// `save(on:)`: an existing document is replaced.
        case update
    }

    /// The database the write targets.
    public let db: Database

    /// Whether this write creates or updates.
    public let operation: Operation

    /// The instant the write stamps into `createdAt` and `updatedAt`, read
    /// once from the database's clock so every stamp in one write agrees, and
    /// snapped to a millisecond BSON stores exactly so it reloads equal.
    public let now: Date

    package init(db: Database, operation: Operation, now: Date) {
        self.db = db
        self.operation = operation
        self.now = now
    }
}
