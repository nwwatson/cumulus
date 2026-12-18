import Foundation

/// A job enqueued on a schedule, declared in `app.cumulus.queue.recurring`
/// (ADR 0040 §6):
///
/// ```swift
/// app.cumulus.queue.recurring = [
///     .everyMinute(PublishScheduledPostsJob()),
///     .daily(hour: 3, SyncStripeSubscriptionJob()),
///     .weekly(on: .monday, hour: 8, SendDigestsJob(frequency: .weekly)),
///     .monthly(on: 1, hour: 8, SendDigestsJob(frequency: .monthly)),
/// ]
/// ```
///
/// Every schedule is in UTC. A schedule's job type is registered by being
/// scheduled: it need not also be in ``JobQueue/jobs``.
///
/// Each tick enqueues one job, across processes (ADR 0040 §6); that job is
/// then delivered at-least-once like any other (see ``Job``). In particular a
/// scheduled job still in `perform` when shutdown's 8-second grace ends is
/// put back and runs again on the next boot, whether or not it finished.
///
/// Rails analogue: an entry in Solid Queue's `config/recurring.yml`. The
/// divergences: the cadence is a typed value, not a cron or natural-language
/// string, and the job is a value, so a schedule naming a deleted job or
/// passing the wrong argument does not compile; and a tick missed while the
/// app was down runs once, late, where Solid Queue drops it. Solid Queue's
/// recurring tasks are at-least-once on a crash in the same way.
public struct Recurring: Sendable {
    /// A day of the week, for ``weekly(on:hour:minute:_:)``.
    public enum Weekday: Sendable, Hashable, CaseIterable {
        case monday, tuesday, wednesday, thursday, friday, saturday, sunday

        /// Days after Monday: Monday is 0, Sunday 6.
        fileprivate var daysAfterMonday: Int {
            switch self {
            case .monday: 0
            case .tuesday: 1
            case .wednesday: 2
            case .thursday: 3
            case .friday: 4
            case .saturday: 5
            case .sunday: 6
            }
        }

        /// The three-letter form used in a schedule's key.
        fileprivate var abbreviation: String {
            switch self {
            case .monday: "mon"
            case .tuesday: "tue"
            case .wednesday: "wed"
            case .thursday: "thu"
            case .friday: "fri"
            case .saturday: "sat"
            case .sunday: "sun"
            }
        }
    }

    /// When a schedule ticks, in UTC.
    package enum Cadence: Sendable, Hashable {
        case everyMinute
        case daily(hour: Int, minute: Int)
        case weekly(Weekday, hour: Int, minute: Int)
        case monthly(day: Int, hour: Int, minute: Int)
    }

    package let cadence: Cadence
    /// The job value each tick enqueues.
    package let job: any Job
    /// The job's type, which the schedule registers.
    package let jobType: any Job.Type

    private init(cadence: Cadence, job: some Job) {
        self.cadence = cadence
        self.job = job
        self.jobType = type(of: job)
    }

    /// Enqueues `job` at the start of every UTC minute.
    ///
    /// ```swift
    /// .everyMinute(PublishScheduledPostsJob())
    /// ```
    ///
    /// Rails analogue: `schedule: every minute` in `config/recurring.yml`.
    public static func everyMinute(_ job: some Job) -> Recurring {
        Recurring(cadence: .everyMinute, job: job)
    }

    /// Enqueues `job` once a day, at `hour`:`minute` UTC.
    ///
    /// ```swift
    /// .daily(hour: 3, SyncStripeSubscriptionJob())
    /// ```
    ///
    /// An `hour` outside 0–23 or a `minute` outside 0–59 is a programmer
    /// error and traps, naming the job and the value. Rails analogue:
    /// `schedule: every day at 3am` in `config/recurring.yml`.
    public static func daily(hour: Int, minute: Int = 0, _ job: some Job) -> Recurring {
        validate("daily", type(of: job), hour: hour, minute: minute)
        return Recurring(cadence: .daily(hour: hour, minute: minute), job: job)
    }

    /// Enqueues `job` once a week, on `day` at `hour`:`minute` UTC.
    ///
    /// ```swift
    /// .weekly(on: .monday, hour: 8, SendDigestsJob(frequency: .weekly))
    /// ```
    ///
    /// An `hour` outside 0–23 or a `minute` outside 0–59 is a programmer
    /// error and traps, naming the job and the value. Rails analogue:
    /// `schedule: "0 8 * * 1"` in `config/recurring.yml`.
    public static func weekly(on day: Weekday, hour: Int, minute: Int = 0, _ job: some Job) -> Recurring {
        validate("weekly", type(of: job), hour: hour, minute: minute)
        return Recurring(cadence: .weekly(day, hour: hour, minute: minute), job: job)
    }

    /// Enqueues `job` once a month, on day `day` at `hour`:`minute` UTC.
    ///
    /// ```swift
    /// .monthly(on: 1, hour: 8, SendDigestsJob(frequency: .monthly))
    /// ```
    ///
    /// `day` is 1–28, so every month has it and there is no month-end rule.
    /// A day outside 1–28, an `hour` outside 0–23 or a `minute` outside 0–59
    /// is a programmer error and traps, naming the job and the value. Rails
    /// analogue: `schedule: "0 8 1 * *"` in `config/recurring.yml`.
    public static func monthly(on day: Int, hour: Int, minute: Int = 0, _ job: some Job) -> Recurring {
        if !(1...28).contains(day) {
            preconditionFailure("Recurring.monthly for \(type(of: job).name): day must be 1–28, got \(day)")
        }
        validate("monthly", type(of: job), hour: hour, minute: minute)
        return Recurring(cadence: .monthly(day: day, hour: hour, minute: minute), job: job)
    }

    private static func validate(_ constructor: String, _ type: any Job.Type, hour: Int, minute: Int) {
        if !(0...23).contains(hour) {
            preconditionFailure("Recurring.\(constructor) for \(type.name): hour must be 0–23, got \(hour)")
        }
        if !(0...59).contains(minute) {
            preconditionFailure(
                "Recurring.\(constructor) for \(type.name): minute must be 0–59, got \(minute)")
        }
    }

    /// The `_id` of this schedule's `cumulus_recurring` document: the job's
    /// stored name and the cadence, as `SendDigestsJob everyMinute`,
    /// `SendDigestsJob daily 03:00`, `SendDigestsJob weekly mon 08:00` or
    /// `SendDigestsJob monthly 1 08:00`.
    /// The job's arguments are not part of it. Stored, so its format must
    /// not change without a reason.
    package var key: String {
        let name = jobType.name
        switch cadence {
        case .everyMinute:
            return "\(name) everyMinute"
        case .daily(let hour, let minute):
            return "\(name) daily \(Self.clock(hour, minute))"
        case .weekly(let day, let hour, let minute):
            return "\(name) weekly \(day.abbreviation) \(Self.clock(hour, minute))"
        case .monthly(let day, let hour, let minute):
            return "\(name) monthly \(day) \(Self.clock(hour, minute))"
        }
    }

    /// `HH:MM`, zero-padded.
    private static func clock(_ hour: Int, _ minute: Int) -> String {
        func padded(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        return "\(padded(hour)):\(padded(minute))"
    }

    // MARK: Ticks

    private static let minute: TimeInterval = 60
    private static let day: TimeInterval = 86_400
    private static let week: TimeInterval = 7 * 86_400
    /// 1970-01-05 00:00 UTC, the first Monday after the epoch, in seconds.
    private static let firstMonday: TimeInterval = 4 * 86_400

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// The greatest tick at or before `instant`: a tick exactly at `instant`
    /// is its own latest tick. Ticks are whole seconds.
    package func latestTick(atOrBefore instant: Date) -> Date {
        let seconds = instant.timeIntervalSince1970
        switch cadence {
        case .everyMinute:
            return Date(timeIntervalSince1970: (seconds / Self.minute).rounded(.down) * Self.minute)
        case .daily(let hour, let minute):
            let anchor = TimeInterval(hour * 3_600 + minute * 60)
            let days = ((seconds - anchor) / Self.day).rounded(.down)
            return Date(timeIntervalSince1970: anchor + days * Self.day)
        case .weekly(let day, let hour, let minute):
            let anchor =
                Self.firstMonday + TimeInterval(day.daysAfterMonday * 86_400 + hour * 3_600 + minute * 60)
            let weeks = ((seconds - anchor) / Self.week).rounded(.down)
            return Date(timeIntervalSince1970: anchor + weeks * Self.week)
        case .monthly(let day, let hour, let minute):
            let month = Self.utc.dateComponents([.year, .month], from: instant)
            let candidate = Self.monthlyTick(
                year: month.year!, month: month.month!, day: day, hour: hour, minute: minute)
            guard candidate > instant else { return candidate }
            let (year, previous) = month.month! == 1 ? (month.year! - 1, 12) : (month.year!, month.month! - 1)
            return Self.monthlyTick(year: year, month: previous, day: day, hour: hour, minute: minute)
        }
    }

    /// The smallest tick after `instant`.
    package func nextTick(after instant: Date) -> Date {
        let latest = latestTick(atOrBefore: instant)
        switch cadence {
        case .everyMinute:
            return latest.addingTimeInterval(Self.minute)
        case .daily:
            return latest.addingTimeInterval(Self.day)
        case .weekly:
            return latest.addingTimeInterval(Self.week)
        case .monthly(let day, let hour, let minute):
            let month = Self.utc.dateComponents([.year, .month], from: latest)
            let (year, next) = month.month! == 12 ? (month.year! + 1, 1) : (month.year!, month.month! + 1)
            return Self.monthlyTick(year: year, month: next, day: day, hour: hour, minute: minute)
        }
    }

    private static func monthlyTick(year: Int, month: Int, day: Int, hour: Int, minute: Int) -> Date {
        let components = DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute, second: 0)
        guard let date = utc.date(from: components) else {
            preconditionFailure("no UTC date for \(year)-\(month)-\(day) \(hour):\(minute)")
        }
        return date
    }
}
