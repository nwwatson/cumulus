/// A queue registry or schedule mistake, found at enqueue or at boot (ADR
/// 0040 §1, §6).
///
/// Rails analogue: none — ActiveJob constantizes a stored class name in the
/// worker and fails there. Cumulus checks the registry before a job is
/// stored, so a forgotten registration fails in the first test that
/// enqueues the job.
public enum QueueError: Error, Hashable, Sendable, CustomStringConvertible {
    /// `enqueue` was given a job whose type is not in
    /// `app.cumulus.queue.jobs`. Nothing was written. `name` is the type's
    /// stored name.
    case unregistered(name: String)

    /// Two registered job types share the stored name `name`; the app is
    /// refused at boot. `first` and `second` are the two types, fully
    /// qualified (`App.Newsletters.SendJob`), so nested types that share a
    /// short name read differently.
    case duplicateName(name: String, first: String, second: String)

    /// Two entries of `app.cumulus.queue.recurring` share the key `key` —
    /// one job type at one cadence, whatever their arguments; the app is
    /// refused at boot. `first` and `second` name the two entries by index
    /// and fully qualified type (`recurring[2] App.SendDigestsJob`).
    case duplicateSchedule(key: String, first: String, second: String)

    public var description: String {
        switch self {
        case .unregistered(let name):
            return "job type \(name) is not registered: for an app job, add \(name).self to "
                + "app.cumulus.queue.jobs; for a framework job, set the configuration that registers it "
                + "(for Cumulus.DeliverMail, app.cumulus.mail.defaultFrom)"
        case .duplicateName(let name, let first, let second):
            return "two job types are stored under the name \(name): \(first) and \(second). "
                + "Override `static var name` on one of them"
        case .duplicateSchedule(let key, let first, let second):
            return "two recurring schedules share the key \(key): \(first) and \(second). "
                + "Remove one, or give them different cadences"
        }
    }
}

/// An error that fails a job at once instead of retrying it: throw one from
/// `perform` when trying again cannot help (a refused address, a record that
/// can never be valid).
///
/// ```swift
/// struct AddressRefused: UnretryableError { var address: String }
/// ```
///
/// Rails analogue: `discard_on` — except the failed job is kept, with its
/// error, rather than discarded, and the error type opts in rather than the
/// job listing it.
public protocol UnretryableError: Error {}
