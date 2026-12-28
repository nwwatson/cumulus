/// A background job: a `Codable` struct whose stored fields are its
/// arguments, and a `perform(_:)` that does the work (ADR 0040).
///
/// ```swift
/// import CumulusData
/// import CumulusQueue
///
/// struct SendNewsletterJob: Job {
///     var newsletterID: ObjectID
///
///     func perform(_ job: JobContext) async throws {
///         guard let newsletter = try await Newsletter.where(\.id == newsletterID).first(on: job.db)
///         else { return }
///         …
///     }
/// }
///
/// // configure(_:)
/// app.cumulus.queue.jobs = [SendNewsletterJob.self]
///
/// // a controller action
/// try await req.queue.enqueue(SendNewsletterJob(newsletterID: newsletter.id))
/// ```
///
/// Rails analogue: an `ApplicationJob` subclass and `perform_later`. The
/// divergences (ADR 0040, "Rails analogue and the divergence"): the
/// arguments are typed fields, encoded to BSON with the job, not
/// GlobalID-serialised positional arguments; and Swift cannot turn a stored
/// name back into a type at runtime, so the app lists every job type in
/// `app.cumulus.queue.jobs`, checked at boot and at enqueue. A type
/// scheduled in `app.cumulus.queue.recurring` is registered by being
/// scheduled and need not be listed.
///
/// **Delivery is at-least-once: every job must be idempotent.** A job runs
/// again when its worker dies or stalls past its lease, when `perform`
/// throws (it is retried up to ``maxAttempts`` times), when the write
/// recording its outcome fails (MongoDB restarting as the job finishes), or
/// when shutdown's grace ends while `perform` is still running, even if
/// `perform` then finishes its work. Write `perform` so a second run does no
/// harm — claim a field with a conditional update before doing the work, or
/// record what was done and skip it.
///
/// **Jobs run inside `App serve`**; there is no worker command. Each
/// process runs up to `app.cumulus.queue.concurrency` jobs at once (default
/// 10) and looks for work every `app.cumulus.queue.pollInterval` (default
/// 1 s) when idle. `db prepare`, `db seed`, `routes`, `assets build` and
/// tests run none.
///
/// **Let cancellation through.** At shutdown running jobs get 8 seconds;
/// then `perform` is cancelled and the job is put back to run again on the
/// next boot, without using an attempt. Let `CancellationError` propagate
/// (`try await` it, or check `Task.checkCancellation()` in a long loop): a
/// job that ignores cancellation holds up shutdown, and its half-done work
/// runs again anyway.
///
/// The stored name is ``name``, which defaults to the type's name: a job
/// renamed in Swift overrides `name` to keep its already-enqueued jobs
/// runnable.
///
/// A job file must `import CumulusQueue`. Without it, `Job` resolves to the
/// standard library's deprecated `_Concurrency.Job`, and the compiler says
/// `'Job' is deprecated: renamed to 'ExecutorJob'` rather than that the type
/// cannot be found.
public protocol Job: Codable, Sendable {
    /// The name the job is stored under, which a worker looks up in
    /// `app.cumulus.queue.jobs` and `recurring` to find the type again. Defaults to the
    /// type's name (`String(describing: Self.self)`).
    ///
    /// Override it when renaming the type, so jobs enqueued under the old
    /// name still run. Two registered types with the same name are refused
    /// at boot. Rails analogue: the job's class name, which ActiveJob stores
    /// and constantizes in the worker.
    static var name: String { get }

    /// How many times the job is tried before it is parked as failed.
    /// Defaults to 5. Rails analogue: `retry_on StandardError, attempts: 5`.
    static var maxAttempts: Int { get }

    /// How long to wait before trying again after attempt `attempt` (1 on
    /// the first run) threw. Defaults to `attempt⁴ + 2` seconds — 3, 18, 83
    /// and 258 s — with no jitter. Rails analogue: `retry_on … wait:
    /// :polynomially_longer`.
    ///
    /// The wait is measured from the instant the attempt was claimed
    /// (``JobContext/now``), not from when it threw: an attempt that ran
    /// longer than the delay is claimable again as soon as it fails.
    static func retryDelay(after attempt: Int) -> Duration

    /// Does the job's work. Throwing retries the job after
    /// ``retryDelay(after:)``, until ``maxAttempts``; throwing an
    /// ``UnretryableError`` fails it at once. Rails analogue: `perform`.
    func perform(_ job: JobContext) async throws
}

extension Job {
    /// The type's name, `String(describing: Self.self)`.
    public static var name: String { String(describing: Self.self) }

    /// Five attempts, ActiveJob's `retry_on` default.
    public static var maxAttempts: Int { 5 }

    /// `attempt⁴ + 2` seconds: ActiveJob's `:polynomially_longer` curve
    /// without its jitter.
    public static func retryDelay(after attempt: Int) -> Duration {
        .seconds(attempt * attempt * attempt * attempt + 2)
    }
}
