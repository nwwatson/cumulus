import CumulusData

/// A tiny persisted document — the fixture app's stand-in for a dummy-app
/// `ActiveRecord` model.
///
/// `Model` is M0's bare protocol (`Codable & Sendable` plus a collection
/// name); M1's `@Model` macro replaces this hand-written conformance with
/// field metadata, dirty tracking and KeyPath→BSON mapping, but it does not
/// change how a page or controller uses `Note`.
struct Note: Model, Equatable {
    var title: String
    var body: String
}
