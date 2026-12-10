/// Thrown by `performEnqueued(at:)` (ADR 0047) after the drain, for the
/// first job the runner failed without its `perform` throwing: the stored
/// name is not registered, the payload no longer decodes, the job was
/// claimed past its `maxAttempts` ("worker lost the job"), or the stored
/// document was not a job record at all.
///
/// The two common causes are a job type missing from
/// `app.cumulus.queue.jobs` after a rename, and a stored payload from an
/// older shape of the type. A test asserts on the fields:
///
/// ```swift
/// let error = await #expect(throws: JobNotPerformed.self) {
///     try await app.cumulus.queue.performEnqueued()
/// }
/// #expect(error?.name == "GhostJob")
/// ```
///
/// A job whose `perform` threw is not this: its own error is rethrown
/// unchanged. Rails analogue: none as a type; ActiveJob raises `NameError`
/// or `ActiveJob::DeserializationError` from inside `perform_enqueued_jobs`.
public struct JobNotPerformed: Error, Hashable, Sendable, CustomStringConvertible {
    /// The job's stored name; `nil` when the stored document was not a job
    /// record, so it had none to read.
    public let name: String?
    /// What the runner recorded as the job's `lastError`.
    public let reason: String

    init(name: String?, reason: String) {
        self.name = name
        self.reason = reason
    }

    public var description: String {
        if let name {
            return "job \(name) was failed without running: \(reason)"
        }
        return "a stored job was failed without running: \(reason)"
    }
}
