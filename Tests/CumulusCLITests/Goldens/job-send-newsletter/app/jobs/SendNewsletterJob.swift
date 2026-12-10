import CumulusData
import CumulusQueue
import Foundation

/// A background job. Rails analogue: `app/jobs/send_newsletter_job.rb`, from
/// `bin/rails generate job`. Enqueue it with
/// `try await req.queue.enqueue(SendNewsletterJob(…))`. Delivery is
/// at-least-once, so `perform` must be idempotent.
struct SendNewsletterJob: Job {
    var newsletterID: ObjectID
    var subject: String
    var sendAt: Date?
    var urgent: Bool

    func perform(_ job: JobContext) async throws {
        // Do the work here: `job.db` is the database, `job.now` the claim instant.
    }
}
