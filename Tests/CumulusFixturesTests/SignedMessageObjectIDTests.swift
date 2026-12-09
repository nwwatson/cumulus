import CumulusCore
import CumulusData
import Foundation
import Testing
import Vapor
import VaporTesting

/// A link that names a document by id, as Prose's unsubscribe link does.
private struct Link: SignedMessage, Equatable {
    static let purpose = "link"
    static let lifetime: Duration = .seconds(30 * 24 * 60 * 60)
    let subscriberID: ObjectID
}

/// The same purpose as ``Link``, with an id that is not an `ObjectID`.
private struct BadLink: SignedMessage {
    static let purpose = "link"
    static let lifetime: Duration = .seconds(30 * 24 * 60 * 60)
    var subscriberID: String = "not-an-id"
}

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// `SignedMessage` with an `ObjectID` payload, through the public API only
/// (ADR 0041 decision 1).
@Suite("SignedMessage ObjectID")
struct SignedMessageObjectIDTests {
    @Test("a token round-trips its ObjectID payload")
    func tokenRoundTrips() async throws {
        let fixed = try #require(ObjectID("507f1f77bcf86cd799439011"))
        try await withApp(configure: { app in try app.cumulus.secrets.configure() }) { app in
            let secrets = app.cumulus.secrets
            for id in [fixed, ObjectID()] {
                let token = try Link(subscriberID: id).sign(with: secrets, now: t0)
                #expect(secrets.verify(token, as: Link.self, now: t0) == Link(subscriberID: id))
            }
        }
    }

    @Test("an id that is not an ObjectID reads nil")
    func badObjectIDIsRejected() async throws {
        try await withApp(configure: { app in try app.cumulus.secrets.configure() }) { app in
            let secrets = app.cumulus.secrets
            let token = try BadLink().sign(with: secrets, now: t0)
            #expect(secrets.verify(token, as: Link.self, now: t0) == nil)
        }
    }
}
