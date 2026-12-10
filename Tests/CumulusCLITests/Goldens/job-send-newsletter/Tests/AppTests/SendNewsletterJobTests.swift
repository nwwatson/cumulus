import CumulusData
import CumulusQueue
import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import App

/// Enqueues `SendNewsletterJob` and drains the queue. It boots through
/// `configure`, so it needs the test database (`CUMULUS_TEST_MONGO_URL`), and
/// fails with "not registered" until the job is listed in
/// `app.cumulus.queue.jobs`. Rails analogue:
/// `test/jobs/send_newsletter_job_test.rb`.
@Suite("SendNewsletterJob")
struct SendNewsletterJobTests {
    @Test("is registered and performs")
    func performs() async throws {
        try await withApp(configure: configure) { app in
            try await app.cumulus.queue.enqueue(
                SendNewsletterJob(
                    newsletterID: ObjectID(), subject: "value", sendAt: Date(timeIntervalSince1970: 0),
                    urgent: true))
            try await app.cumulus.queue.performEnqueued()
            #expect(try await app.cumulus.queue.enqueued(SendNewsletterJob.self).isEmpty)
        }
    }
}
