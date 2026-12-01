import CumulusData
import Foundation
import Testing

// `stampTimestamps(at:creating:)` on compiled `@Model` structs (#203, ADR
// 0026 §8), with no database. These are the Linux proof of the macro's
// expansion: `CumulusDataMacrosTests` runs on macOS only.

@Model("stamp_both")
private struct Both: Equatable {
    var id: ObjectID
    var createdAt: Date
    var updatedAt: Date
}

@Model("stamp_created")
private struct CreatedOnly: Equatable {
    var id: ObjectID
    var createdAt: Date
}

@Model("stamp_updated")
private struct UpdatedOnly: Equatable {
    var id: ObjectID
    var updatedAt: Date
}

@Model("stamp_neither")
private struct Neither: Equatable {
    var id: ObjectID
    var title: String
}

@Model("stamp_unstampable")
private struct Unstampable: Equatable {
    var id: ObjectID
    var createdAt: Date?
    let updatedAt: Date
}

private let before = Date(timeIntervalSince1970: 1_600_000_000)
private let now = Date(timeIntervalSince1970: 1_700_000_000)

/// Reaches `stampTimestamps` the way `create` and `save` do: through a
/// generic, which dispatches only to a protocol requirement's witness.
private func stamp<M: Model>(_ model: inout M, creating: Bool) {
    model.stampTimestamps(at: now, creating: creating)
}

@Suite("Timestamp stamping")
struct TimestampStampingTests {
    @Test("creating sets both timestamps")
    func creatingSetsBoth() {
        var model = Both(id: ObjectID(), createdAt: before, updatedAt: before)
        model.stampTimestamps(at: now, creating: true)
        #expect(model.createdAt == now)
        #expect(model.updatedAt == now)
    }

    @Test("updating sets updatedAt and leaves createdAt")
    func updatingSetsUpdatedAtOnly() {
        var model = Both(id: ObjectID(), createdAt: before, updatedAt: before)
        model.stampTimestamps(at: now, creating: false)
        #expect(model.createdAt == before)
        #expect(model.updatedAt == now)
    }

    @Test("a createdAt-only model is stamped on create, untouched on update")
    func createdAtOnly() {
        var created = CreatedOnly(id: ObjectID(), createdAt: before)
        created.stampTimestamps(at: now, creating: true)
        #expect(created.createdAt == now)

        var updated = CreatedOnly(id: ObjectID(), createdAt: before)
        updated.stampTimestamps(at: now, creating: false)
        #expect(updated.createdAt == before)
    }

    @Test("an updatedAt-only model is stamped on create and on update")
    func updatedAtOnly() {
        var created = UpdatedOnly(id: ObjectID(), updatedAt: before)
        created.stampTimestamps(at: now, creating: true)
        #expect(created.updatedAt == now)

        var updated = UpdatedOnly(id: ObjectID(), updatedAt: before)
        updated.stampTimestamps(at: now, creating: false)
        #expect(updated.updatedAt == now)
    }

    @Test("a model with neither field is unchanged by the default")
    func neitherIsUnchanged() {
        let original = Neither(id: ObjectID(), title: "t")
        var model = original
        model.stampTimestamps(at: now, creating: true)
        model.stampTimestamps(at: now, creating: false)
        #expect(model == original)
    }

    @Test("Date? and let timestamps keep their values")
    func unstampableKeepValues() {
        let original = Unstampable(id: ObjectID(), createdAt: before, updatedAt: before)
        var model = original
        model.stampTimestamps(at: now, creating: true)
        #expect(model == original)

        var empty = Unstampable(id: ObjectID(), createdAt: nil, updatedAt: before)
        empty.stampTimestamps(at: now, creating: true)
        #expect(empty.createdAt == nil)
    }

    @Test("a generic caller reaches the macro's method, not the default")
    func genericCallerReachesTheWitness() {
        var both = Both(id: ObjectID(), createdAt: before, updatedAt: before)
        stamp(&both, creating: true)
        #expect(both.createdAt == now)
        #expect(both.updatedAt == now)

        var updated = UpdatedOnly(id: ObjectID(), updatedAt: before)
        stamp(&updated, creating: false)
        #expect(updated.updatedAt == now)
    }
}
