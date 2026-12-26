import CumulusCore
import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// ADR 0094 (#554) against a real server: a save of a copy read before an
// upload or a removal cannot write back an attachment whose file is gone,
// at the top level or inside an `@Embedded` value, and every swap purges
// exactly the file it replaced. The suite is the only writer of
// `stale_attachment_sites` and drops it around every case.

@Embedded
private struct Branding: Equatable {
    var footer = ""
    var logo: CumulusCore.Attachment?
}

@Model("stale_attachment_sites")
private struct Site: Equatable {
    var id: ObjectID
    var name: String
    var branding: Branding = Branding()
    var banner: CumulusCore.Attachment?

    static var readonlyFields: [PartialKeyPath<Site>] { [\.banner, \.branding.logo] }
    static var validations: [ValidationRule<Site>] { [.presence(\.name)] }
}

private struct Fixture {
    let app: Application
    let db: Database
    let root: String
    var store: AttachmentStore { app.cumulus.attachments }

    func image(_ filename: String, _ bytes: [UInt8] = TestImages.png) async throws -> CumulusCore.Attachment {
        try await store.store(Data(bytes), filename: filename, accepting: .images)
    }

    func stored(_ site: Site) async throws -> Site { try await Site.find(\.id, site.id, on: db) }

    /// The keys on disk, to compare with the attachments that should be.
    func files() -> [String] { keyDirectories(under: root) }
}

private func keys(_ attachments: CumulusCore.Attachment...) -> [String] {
    attachments.map(\.key.description).sorted()
}

/// Runs `body` with a stored site that has a banner and a logo.
private func withSite(_ body: (Fixture, Site) async throws -> Void) async throws {
    try await withApp { app in
        let root = try app.cumulus.attachments.configureTemporaryRoot()
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        let fixture = Fixture(app: app, db: db, root: root)
        func drop() async { try? await db.mongo[Site.collection].drop() }
        await drop()
        do {
            var site = Site(id: ObjectID(), name: "Site")
            site.branding = Branding(footer: "old", logo: try await fixture.image("logo.png"))
            site.banner = try await fixture.image("banner.png")
            try await site.create(on: db)
            try await body(fixture, site)
        } catch {
            await drop()
            throw error
        }
        await drop()
    }
}

@Suite(
    "Stale attachment saves", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct StaleAttachmentSaveTests {
    @Test("a stale save keeps the image an upload stored, and writes everything else")
    func staleSaveKeepsTheUpload() async throws {
        try await withSite { fixture, site in
            var stale = site
            var fresh = site
            for field in [\Site.banner, \Site.branding.logo] {
                try await fixture.store.attach(
                    try spooledUpload(TestImages.gif, under: fixture.root), to: field, of: &fresh,
                    on: fixture.db
                ) { try await $0.save(on: fixture.db) }
            }
            stale.name = "Renamed"
            stale.branding.footer = "$branding.logo"  // text, not a field path
            try await stale.save(on: fixture.db)

            let stored = try await fixture.stored(site)
            #expect(stored.name == "Renamed")
            #expect(stored.branding.footer == "$branding.logo")
            #expect(stored.banner == fresh.banner)
            #expect(stored.branding.logo == fresh.branding.logo)
            let banner = try #require(fresh.banner)
            let logo = try #require(fresh.branding.logo)
            #expect(fixture.files() == keys(banner, logo))
        }
    }

    @Test("a stale save does not bring back a purged image")
    func staleSaveAfterPurge() async throws {
        try await withSite { fixture, site in
            var stale = site
            var fresh = site
            try await fixture.store.purge(\.branding.logo, of: &fresh, on: fixture.db)
            try await fixture.store.purge(\.banner, of: &fresh, on: fixture.db)
            #expect(fresh.branding.logo == nil)
            #expect(fresh.banner == nil)
            #expect(fixture.files().isEmpty)

            stale.branding.footer = "new"
            try await stale.save(on: fixture.db)
            let raw = try #require(try await fixture.db.mongo[Site.collection].findOne(["_id": site.id]))
            #expect(raw["banner"] == nil)
            let branding = try #require(raw["branding"] as? Document)
            #expect(branding.keys == ["footer"])
            #expect(branding["footer"] as? String == "new")
        }
    }

    @Test("two uploads from the same loaded copy leave the last one's file only")
    func concurrentUploadsLeaveNoOrphan() async throws {
        try await withSite { fixture, site in
            var first = site
            var second = site
            let kept = try #require(site.branding.logo)
            let a = try await fixture.image("a.png")
            let b = try await fixture.image("b.png")
            try await fixture.store.attach(a, to: \.banner, of: &first, on: fixture.db) {
                try await $0.save(on: fixture.db)
            }
            try await fixture.store.attach(b, to: \.banner, of: &second, on: fixture.db) {
                try await $0.save(on: fixture.db)
            }
            #expect(try await fixture.stored(site).banner == b)
            #expect(fixture.files() == keys(b, kept))
        }
    }

    @Test("purge removes the stored file, not the one a stale copy carries")
    func purgeRemovesTheStoredFile() async throws {
        try await withSite { fixture, site in
            var stale = site
            var fresh = site
            let kept = try #require(site.branding.logo)
            try await fixture.store.attach(
                try await fixture.image("new.png"), to: \.banner, of: &fresh, on: fixture.db
            ) { try await $0.save(on: fixture.db) }
            try await fixture.store.purge(\.banner, of: &stale, on: fixture.db)
            #expect(try await fixture.stored(site).banner == nil)
            #expect(fixture.files() == keys(kept))

            // Nothing stored, then no document: neither is an error.
            try await fixture.store.purge(\.banner, of: &stale, on: fixture.db)
            try await site.delete(on: fixture.db)
            try await fixture.store.purge(\.branding.logo, of: &stale, on: fixture.db)
            #expect(stale.branding.logo == nil)
        }
    }

    @Test("a stored image whose save fails is purged, and the old one stays")
    func failedSavePurgesTheStoredImage() async throws {
        try await withSite { fixture, site in
            var edited = site
            edited.name = ""
            let before = fixture.files()
            await #expect(throws: ValidationFailed<Site>.self) {
                try await fixture.store.attach(
                    try await fixture.image("new.png"), to: \.banner, of: &edited, on: fixture.db
                ) { try await $0.save(on: fixture.db) }
            }
            #expect(edited.banner == site.banner)
            let stored = try await fixture.stored(site)
            #expect(stored == site)
            #expect(fixture.files() == before)
        }
    }

    @Test("a document deleted between the save and the image is ModelNotFound, and the new file goes")
    func deletedMidway() async throws {
        try await withSite { fixture, site in
            var edited = site
            let before = fixture.files()
            await #expect(throws: ModelNotFound<Site>.self) {
                try await fixture.store.attach(
                    try await fixture.image("new.png"), to: \.banner, of: &edited, on: fixture.db
                ) {
                    try await $0.save(on: fixture.db)
                    try await $0.delete(on: fixture.db)
                }
            }
            #expect(edited.banner == site.banner)
            #expect(fixture.files() == before)
        }
    }

    @Test("when the image write itself fails, both files stay and the document keeps the old image")
    func failedSwapKeepsTheNewFile() async throws {
        try await withSite { fixture, site in
            // A second site holds a GIF banner under a unique index on the
            // type, so the server refuses the swap but not the save.
            var other = Site(id: ObjectID(), name: "Other")
            other.banner = try await fixture.image("other.gif", TestImages.gif)
            try await other.create(on: fixture.db)
            var index = CreateIndexes.Index(named: "one_per_type", keys: ["banner.contentType": 1])
            index.unique = true
            try await fixture.db.mongo[Site.collection].createIndexes([index])

            var edited = site
            edited.name = "Edited"
            let new = try await fixture.image("new.gif", TestImages.gif)
            let error = await #expect(throws: UpdateFailed<Site>.self) {
                try await fixture.store.attach(new, to: \.banner, of: &edited, on: fixture.db) {
                    try await $0.save(on: fixture.db)
                }
            }
            #expect(error?.code == 11000)
            let stored = try await fixture.stored(site)
            #expect(stored.name == "Edited")
            #expect(stored.banner == site.banner)
            #expect(await fixture.store.exists(new))
            let old = try #require(site.banner)
            #expect(await fixture.store.exists(old))
        }
    }

    @Test("db prepare refuses a model with an unlisted attachment")
    func prepareRefusesAnUnlistedAttachment() async throws {
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            let error = await #expect(throws: InvalidReadonlyFields.self) {
                _ = try await IndexPreparer.prepare(models: [UnlistedLogo.self], on: db, options: .init())
            }
            #expect(
                error?.message.hasPrefix("UnlistedLogo.readonlyFields: branding.logo is an Attachment")
                    == true)
        }
    }
}

private typealias Picture = CumulusCore.Attachment

@Model("unlisted_banner_probe")
private struct UnlistedBanner {
    var id: ObjectID
    var banner: Picture?
}

@Model("unlisted_logo_probe")
private struct UnlistedLogo {
    var id: ObjectID
    var branding: Branding = Branding()
}

@Model("listed_group_probe")
private struct ListedGroup {
    var id: ObjectID
    var branding: Branding = Branding()
    /// `attach` does not take a private file, so it need not be listed.
    var file: PrivateAttachment?

    static var readonlyFields: [PartialKeyPath<ListedGroup>] { [\.branding] }
}

@Suite("Unlisted attachments")
struct UnlistedAttachmentTests {
    @Test("an unlisted Attachment? is named, embedded or behind a type alias; a listed group covers its own")
    func problems() throws {
        let banner = try #require(UnlistedBanner.registrationProblem)
        #expect(banner.hasPrefix("UnlistedBanner.readonlyFields: banner is an Attachment"))
        #expect(banner.contains("add \\.banner"))
        let logo = try #require(UnlistedLogo.registrationProblem)
        #expect(logo.contains("add \\.branding.logo"))
        #expect(ListedGroup.registrationProblem == nil)
        #expect(Site.registrationProblem == nil)
        // `save` itself does not refuse an unlisted attachment.
        #expect(UnlistedBanner.readonlyFieldsProblem == nil)
    }

    @Test("registering a model with an unlisted attachment stops the app")
    func registeringTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            try await withApp { app in
                app.cumulus.models = [UnlistedLogo.self]
            }
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("UnlistedLogo.readonlyFields: branding.logo is an Attachment"))
        #else
            _ = result
        #endif
    }

    @Test("attach's check of an unregistered model's own field traps")
    func attachPathTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = UnlistedBanner.attachmentPath(\.banner)
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("UnlistedBanner.readonlyFields: banner is an Attachment"))
        #else
            _ = result
        #endif
        #expect(Site.attachmentPath(\.branding.logo) == "branding.logo")
    }
}
