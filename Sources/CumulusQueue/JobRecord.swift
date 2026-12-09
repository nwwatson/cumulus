import CumulusData
import Foundation
import MongoKitten

/// One stored job: a document of `cumulus_jobs` (ADR 0040 §3).
///
/// `package`, never `public`: it holds a driver `Document`, and apps reach
/// the queue through `Job` and `JobQueue` only. `db prepare` creates its
/// index because `app.cumulus.queue.jobs` registers it as a framework model.
@Model("cumulus_jobs")
package struct JobRecord {
    /// For people reading the collection; no query depends on it.
    package enum State: String, Codable, Sendable {
        case ready
        case running
        case failed
    }

    package var id: ObjectID
    /// The type's stored name, `Job.name`.
    package var name: String
    /// The encoded job.
    package var payload: Document
    package var state: State
    /// When the job may next be claimed: for a ready job, when it may run;
    /// for a running job, when its claim expires. Absent once failed.
    package var availableAt: Date?
    /// Claims so far.
    package var attempts: Int
    /// A fresh id per claim; absent when the job is not running.
    package var claim: ObjectID?
    /// The last failure's description.
    package var lastError: String?
    package var enqueuedAt: Date
    package var failedAt: Date?

    /// Serves the claim's filter and sort, and — being sparse — never holds
    /// a failed job, which has no `availableAt` (ADR 0040 §4).
    package static var indexes: [Index<JobRecord>] { [Index(\.availableAt, sparse: true)] }

    package init(
        id: ObjectID, name: String, payload: Document, state: State, availableAt: Date?, attempts: Int,
        claim: ObjectID? = nil, lastError: String? = nil, enqueuedAt: Date, failedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.payload = payload
        self.state = state
        self.availableAt = availableAt
        self.attempts = attempts
        self.claim = claim
        self.lastError = lastError
        self.enqueuedAt = enqueuedAt
        self.failedAt = failedAt
    }
}
