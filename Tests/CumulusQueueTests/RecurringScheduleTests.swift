import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusQueue

// ADR 0040 §1 and §6 without a database: the UTC arithmetic of the four
// cadences, the schedule keys, the traps on a malformed declaration, and
// the registry and boot check a schedule takes part in.

/// The UTC instant `y-m-d h:mi:s`.
private func utc(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar.date(
        from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi, second: s))!
}

private struct DigestJob: Job, Equatable {
    var frequency: String
    func perform(_ job: JobContext) async throws {}
}

private struct TickJob: Job {
    func perform(_ job: JobContext) async throws {}
}

/// Stored as `LegacyName`.
private struct RenamedJob: Job {
    static var name: String { "LegacyName" }
    func perform(_ job: JobContext) async throws {}
}

/// Stored as `TickJob`, like ``TickJob``, but a different type.
private enum Elsewhere {
    struct TickJob: Job {
        func perform(_ job: JobContext) async throws {}
    }
}

/// One arithmetic case: from `instant`, the latest tick at or before it and
/// the first tick after it.
private struct TickCase: Sendable, CustomTestStringConvertible {
    var instant: Date
    var latest: Date
    var next: Date

    var testDescription: String { "\(instant)" }
}

private func check(
    _ schedule: Recurring, _ cases: [TickCase], sourceLocation: SourceLocation = #_sourceLocation
) {
    for item in cases {
        #expect(
            schedule.latestTick(atOrBefore: item.instant) == item.latest, "latest from \(item.instant)",
            sourceLocation: sourceLocation)
        #expect(
            schedule.nextTick(after: item.instant) == item.next, "next after \(item.instant)",
            sourceLocation: sourceLocation)
    }
}

@Suite("Recurring schedules")
struct RecurringScheduleTests {
    // MARK: Arithmetic

    @Test("everyMinute ticks on each whole UTC minute, across hour, day, year and leap-day ends")
    func nextTickEveryMinute() {
        check(
            .everyMinute(TickJob()),
            [
                TickCase(
                    instant: utc(2027, 1, 15, 8, 0, 30), latest: utc(2027, 1, 15, 8, 0),
                    next: utc(2027, 1, 15, 8, 1)),
                TickCase(
                    instant: utc(2027, 1, 15, 8, 1), latest: utc(2027, 1, 15, 8, 1),
                    next: utc(2027, 1, 15, 8, 2)),
                TickCase(
                    instant: utc(2027, 1, 15, 8, 1).addingTimeInterval(0.25), latest: utc(2027, 1, 15, 8, 1),
                    next: utc(2027, 1, 15, 8, 2)),
                TickCase(
                    instant: utc(2027, 1, 15, 8, 59, 30), latest: utc(2027, 1, 15, 8, 59),
                    next: utc(2027, 1, 15, 9, 0)),
                TickCase(
                    instant: utc(2027, 1, 15, 23, 59, 59), latest: utc(2027, 1, 15, 23, 59),
                    next: utc(2027, 1, 16, 0, 0)),
                TickCase(
                    instant: utc(2026, 12, 31, 23, 59, 30), latest: utc(2026, 12, 31, 23, 59),
                    next: utc(2027, 1, 1, 0, 0)),
                TickCase(
                    instant: utc(2028, 2, 29, 23, 59, 30), latest: utc(2028, 2, 29, 23, 59),
                    next: utc(2028, 3, 1, 0, 0)),
            ])
    }

    @Test("daily at 03:00 ticks once a day, across month, year and leap-February ends")
    func nextTickDaily() {
        check(
            .daily(hour: 3, TickJob()),
            [
                TickCase(
                    instant: utc(2027, 1, 15, 2, 59, 59), latest: utc(2027, 1, 14, 3),
                    next: utc(2027, 1, 15, 3)),
                TickCase(
                    instant: utc(2027, 1, 15, 3), latest: utc(2027, 1, 15, 3), next: utc(2027, 1, 16, 3)),
                TickCase(
                    instant: utc(2027, 1, 15, 3).addingTimeInterval(0.25), latest: utc(2027, 1, 15, 3),
                    next: utc(2027, 1, 16, 3)),
                TickCase(
                    instant: utc(2027, 1, 31, 12), latest: utc(2027, 1, 31, 3), next: utc(2027, 2, 1, 3)),
                TickCase(
                    instant: utc(2026, 12, 31, 23, 59, 59), latest: utc(2026, 12, 31, 3),
                    next: utc(2027, 1, 1, 3)),
                TickCase(
                    instant: utc(2028, 2, 28, 3), latest: utc(2028, 2, 28, 3), next: utc(2028, 2, 29, 3)),
                TickCase(
                    instant: utc(2028, 2, 29, 2, 59, 59), latest: utc(2028, 2, 28, 3),
                    next: utc(2028, 2, 29, 3)),
                TickCase(
                    instant: utc(2028, 2, 29, 12), latest: utc(2028, 2, 29, 3), next: utc(2028, 3, 1, 3)),
                TickCase(
                    instant: utc(2027, 2, 28, 12), latest: utc(2027, 2, 28, 3), next: utc(2027, 3, 1, 3)),
            ])
    }

    @Test("daily with a minute ticks at that minute")
    func nextTickDailyWithMinute() {
        check(
            .daily(hour: 23, minute: 59, TickJob()),
            [
                TickCase(
                    instant: utc(2027, 1, 15, 23, 58), latest: utc(2027, 1, 14, 23, 59),
                    next: utc(2027, 1, 15, 23, 59)),
                TickCase(
                    instant: utc(2027, 1, 15, 23, 59), latest: utc(2027, 1, 15, 23, 59),
                    next: utc(2027, 1, 16, 23, 59)),
                TickCase(
                    instant: utc(2027, 1, 16, 0, 0), latest: utc(2027, 1, 15, 23, 59),
                    next: utc(2027, 1, 16, 23, 59)),
            ])
        check(
            .daily(hour: 0, TickJob()),
            [TickCase(instant: utc(2027, 1, 15), latest: utc(2027, 1, 15), next: utc(2027, 1, 16))])
    }

    @Test("weekly on Monday 08:00 ticks once a week, across month, year and leap-February ends")
    func nextTickWeekly() {
        check(
            .weekly(on: .monday, hour: 8, TickJob()),
            [
                // Monday 2027-01-04, a second before and exactly at the tick.
                TickCase(
                    instant: utc(2027, 1, 4, 7, 59, 59), latest: utc(2026, 12, 28, 8),
                    next: utc(2027, 1, 4, 8)),
                TickCase(instant: utc(2027, 1, 4, 8), latest: utc(2027, 1, 4, 8), next: utc(2027, 1, 11, 8)),
                // Sunday 2027-01-10.
                TickCase(
                    instant: utc(2027, 1, 10, 12), latest: utc(2027, 1, 4, 8), next: utc(2027, 1, 11, 8)),
                // Across a month end.
                TickCase(
                    instant: utc(2027, 1, 30, 12), latest: utc(2027, 1, 25, 8), next: utc(2027, 2, 1, 8)),
                // Across a year end, from Wednesday 2026-12-30.
                TickCase(
                    instant: utc(2026, 12, 30, 12), latest: utc(2026, 12, 28, 8), next: utc(2027, 1, 4, 8)),
                // Leap February: after Monday 2028-02-28 08:00 comes 2028-03-06.
                TickCase(
                    instant: utc(2028, 2, 29, 12), latest: utc(2028, 2, 28, 8), next: utc(2028, 3, 6, 8)),
                TickCase(instant: utc(2028, 2, 28, 8), latest: utc(2028, 2, 28, 8), next: utc(2028, 3, 6, 8)),
            ])
    }

    @Test("weekly with a minute ticks at that minute")
    func nextTickWeeklyWithMinute() {
        check(
            .weekly(on: .monday, hour: 8, minute: 30, TickJob()),
            [
                TickCase(
                    instant: utc(2027, 1, 4, 8, 29, 59), latest: utc(2026, 12, 28, 8, 30),
                    next: utc(2027, 1, 4, 8, 30)),
                TickCase(
                    instant: utc(2027, 1, 4, 8, 30), latest: utc(2027, 1, 4, 8, 30),
                    next: utc(2027, 1, 11, 8, 30)),
                TickCase(
                    instant: utc(2027, 1, 4, 9), latest: utc(2027, 1, 4, 8, 30), next: utc(2027, 1, 11, 8, 30)
                ),
            ])
        // Friday 2027-01-15 08:00 is `t0`.
        check(
            .weekly(on: .friday, hour: 8, TickJob()),
            [TickCase(instant: utc(2027, 1, 15, 8), latest: utc(2027, 1, 15, 8), next: utc(2027, 1, 22, 8))])
        check(
            .weekly(on: .sunday, hour: 23, minute: 59, TickJob()),
            [
                TickCase(
                    instant: utc(2027, 1, 4), latest: utc(2027, 1, 3, 23, 59), next: utc(2027, 1, 10, 23, 59))
            ])
    }

    @Test("monthly ticks on its day each month, across month and year ends and a leap February")
    func nextTickMonthly() {
        check(
            .monthly(on: 1, hour: 8, TickJob()),
            [
                TickCase(instant: utc(2027, 1, 31, 12), latest: utc(2027, 1, 1, 8), next: utc(2027, 2, 1, 8)),
                TickCase(instant: utc(2026, 12, 15), latest: utc(2026, 12, 1, 8), next: utc(2027, 1, 1, 8)),
                TickCase(instant: utc(2027, 3, 1, 8), latest: utc(2027, 3, 1, 8), next: utc(2027, 4, 1, 8)),
                TickCase(
                    instant: utc(2027, 3, 1, 7, 59, 59), latest: utc(2027, 2, 1, 8), next: utc(2027, 3, 1, 8)),
                TickCase(instant: utc(2027, 1, 1, 7), latest: utc(2026, 12, 1, 8), next: utc(2027, 1, 1, 8)),
            ])
        check(
            .monthly(on: 28, hour: 8, TickJob()),
            [
                TickCase(
                    instant: utc(2028, 2, 29, 12), latest: utc(2028, 2, 28, 8), next: utc(2028, 3, 28, 8)),
                TickCase(
                    instant: utc(2027, 2, 28, 9), latest: utc(2027, 2, 28, 8), next: utc(2027, 3, 28, 8)),
                TickCase(instant: utc(2028, 12, 31), latest: utc(2028, 12, 28, 8), next: utc(2029, 1, 28, 8)),
            ])
        check(
            .monthly(on: 15, hour: 23, minute: 45, TickJob()),
            [
                TickCase(
                    instant: utc(2027, 1, 15, 23, 45, 1), latest: utc(2027, 1, 15, 23, 45),
                    next: utc(2027, 2, 15, 23, 45))
            ])
    }

    @Test("every cadence brackets the instant: latest <= instant < next, and each tick maps back to itself")
    func nextTickBracketsTheInstant() {
        let schedules: [Recurring] = [
            .everyMinute(TickJob()),
            .daily(hour: 3, TickJob()),
            .daily(hour: 0, minute: 0, TickJob()),
            .daily(hour: 23, minute: 59, TickJob()),
            .weekly(on: .monday, hour: 8, TickJob()),
            .weekly(on: .thursday, hour: 0, TickJob()),
            .weekly(on: .wednesday, hour: 23, minute: 59, TickJob()),
            .monthly(on: 1, hour: 8, TickJob()),
            .monthly(on: 28, hour: 0, minute: 0, TickJob()),
            .monthly(on: 13, hour: 17, minute: 7, TickJob()),
        ]
        // Every 7 h 13 min 17.5 s across 2026–2029 and around the epoch.
        let starts = [utc(2026, 11, 1), utc(1969, 12, 20)]
        for schedule in schedules {
            for start in starts {
                for step in 0..<400 {
                    let instant = start.addingTimeInterval(Double(step) * 26_597.5)
                    let latest = schedule.latestTick(atOrBefore: instant)
                    let next = schedule.nextTick(after: instant)
                    #expect(latest <= instant, "\(schedule.key) at \(instant)")
                    #expect(instant < next, "\(schedule.key) at \(instant)")
                    #expect(schedule.latestTick(atOrBefore: next) == next, "\(schedule.key) at \(instant)")
                    #expect(schedule.nextTick(after: latest) == next, "\(schedule.key) at \(instant)")
                    #expect(latest.timeIntervalSince1970.rounded() == latest.timeIntervalSince1970)
                }
            }
        }
    }

    // MARK: Keys

    @Test("a schedule's key is the job's stored name and its cadence")
    func scheduleKeys() {
        #expect(Recurring.everyMinute(TickJob()).key == "TickJob everyMinute")
        #expect(Recurring.weekly(on: .monday, hour: 8, TickJob()).key == "TickJob weekly mon 08:00")
        #expect(
            Recurring.weekly(on: .sunday, hour: 23, minute: 5, TickJob()).key == "TickJob weekly sun 23:05")
        #expect(
            Recurring.monthly(on: 1, hour: 8, DigestJob(frequency: "monthly")).key
                == "DigestJob monthly 1 08:00")
        #expect(Recurring.monthly(on: 28, hour: 0, minute: 30, TickJob()).key == "TickJob monthly 28 00:30")
        #expect(Recurring.everyMinute(RenamedJob()).key == "LegacyName everyMinute")
        #expect(Recurring.daily(hour: 3, TickJob()).key == "TickJob daily 03:00")
        #expect(Recurring.daily(hour: 3, minute: 5, TickJob()).key == "TickJob daily 03:05")
        #expect(Recurring.daily(hour: 23, minute: 30, RenamedJob()).key == "LegacyName daily 23:30")
        let days: [Recurring.Weekday] = [
            .monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday,
        ]
        #expect(
            days.map { Recurring.weekly(on: $0, hour: 1, TickJob()).key }
                == ["mon", "tue", "wed", "thu", "fri", "sat", "sun"].map { "TickJob weekly \($0) 01:00" })
    }

    // MARK: Traps

    @Test("monthly with a day outside 1–28 traps, naming the job and the day")
    func monthlyDayOutOfRangeTraps() async throws {
        let zero = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Recurring.monthly(on: 0, hour: 8, DigestJob(frequency: "monthly"))
        }
        let twentyNine = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Recurring.monthly(on: 29, hour: 8, DigestJob(frequency: "monthly"))
        }
        #if DEBUG
            let zeroErr = String(decoding: try #require(zero).standardErrorContent, as: UTF8.self)
            #expect(zeroErr.contains("Recurring.monthly for DigestJob: day must be 1–28, got 0"))
            let twentyNineErr = String(decoding: try #require(twentyNine).standardErrorContent, as: UTF8.self)
            #expect(twentyNineErr.contains("Recurring.monthly for DigestJob: day must be 1–28, got 29"))
        #else
            _ = (zero, twentyNine)
        #endif
    }

    @Test("an hour outside 0–23 traps on monthly and on weekly, naming the job and the hour")
    func hourOutOfRangeTraps() async throws {
        let monthly = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Recurring.monthly(on: 1, hour: 24, DigestJob(frequency: "monthly"))
        }
        let weekly = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Recurring.weekly(on: .monday, hour: -1, TickJob())
        }
        #if DEBUG
            let monthlyErr = String(decoding: try #require(monthly).standardErrorContent, as: UTF8.self)
            #expect(monthlyErr.contains("Recurring.monthly for DigestJob: hour must be 0–23, got 24"))
            let weeklyErr = String(decoding: try #require(weekly).standardErrorContent, as: UTF8.self)
            #expect(weeklyErr.contains("Recurring.weekly for TickJob: hour must be 0–23, got -1"))
        #else
            _ = (monthly, weekly)
        #endif
    }

    @Test("a minute outside 0–59 traps on monthly and on weekly, naming the job and the minute")
    func minuteOutOfRangeTraps() async throws {
        let monthly = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Recurring.monthly(on: 1, hour: 8, minute: 60, DigestJob(frequency: "monthly"))
        }
        let weekly = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Recurring.weekly(on: .monday, hour: 8, minute: 60, RenamedJob())
        }
        #if DEBUG
            let monthlyErr = String(decoding: try #require(monthly).standardErrorContent, as: UTF8.self)
            #expect(monthlyErr.contains("Recurring.monthly for DigestJob: minute must be 0–59, got 60"))
            let weeklyErr = String(decoding: try #require(weekly).standardErrorContent, as: UTF8.self)
            #expect(weeklyErr.contains("Recurring.weekly for LegacyName: minute must be 0–59, got 60"))
        #else
            _ = (monthly, weekly)
        #endif
    }

    @Test("a daily hour outside 0–23 traps, naming the job and the hour")
    func dailyHourOutOfRangeTraps() async throws {
        let high = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Recurring.daily(hour: 24, TickJob())
        }
        let low = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Recurring.daily(hour: -1, RenamedJob())
        }
        #if DEBUG
            let highErr = String(decoding: try #require(high).standardErrorContent, as: UTF8.self)
            #expect(highErr.contains("Recurring.daily for TickJob: hour must be 0–23, got 24"))
            let lowErr = String(decoding: try #require(low).standardErrorContent, as: UTF8.self)
            #expect(lowErr.contains("Recurring.daily for LegacyName: hour must be 0–23, got -1"))
        #else
            _ = (high, low)
        #endif
    }

    @Test("a daily minute outside 0–59 traps, naming the job and the minute")
    func dailyMinuteOutOfRangeTraps() async throws {
        let high = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Recurring.daily(hour: 3, minute: 60, TickJob())
        }
        let low = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Recurring.daily(hour: 3, minute: -1, TickJob())
        }
        #if DEBUG
            let highErr = String(decoding: try #require(high).standardErrorContent, as: UTF8.self)
            #expect(highErr.contains("Recurring.daily for TickJob: minute must be 0–59, got 60"))
            let lowErr = String(decoding: try #require(low).standardErrorContent, as: UTF8.self)
            #expect(lowErr.contains("Recurring.daily for TickJob: minute must be 0–59, got -1"))
        #else
            _ = (high, low)
        #endif
    }

    // MARK: Registry and boot

    @Test("two schedules with the same key are refused at boot, naming the key and both entries")
    func duplicateScheduleIsRefusedAtBoot() async throws {
        try await withApp { app in
            app.cumulus.queue.recurring = [
                .weekly(on: .monday, hour: 8, DigestJob(frequency: "weekly")),
                .everyMinute(TickJob()),
                .everyMinute(TickJob()),
            ]
            let error = try await #require(throws: QueueError.self) { try await app.asyncBoot() }
            let type = String(reflecting: TickJob.self)
            #expect(
                error
                    == .duplicateSchedule(
                        key: "TickJob everyMinute", first: "recurring[1] \(type)",
                        second: "recurring[2] \(type)"))
            #expect(error.description.contains("TickJob everyMinute"))
            #expect(error.description.contains("recurring[1]"))
            #expect(error.description.contains("recurring[2]"))
        }
    }

    @Test("two schedules of one job type and cadence but different arguments are a duplicate")
    func duplicateScheduleIgnoresPayload() async throws {
        try await withApp { app in
            app.cumulus.queue.recurring = [
                .monthly(on: 1, hour: 8, DigestJob(frequency: "a")),
                .monthly(on: 1, hour: 8, DigestJob(frequency: "b")),
            ]
            let error = try await #require(throws: QueueError.self) { try await app.asyncBoot() }
            guard case .duplicateSchedule(let key, _, _) = error else {
                Issue.record("expected duplicateSchedule, got \(error)")
                return
            }
            #expect(key == "DigestJob monthly 1 08:00")
            #expect(!error.description.contains("\"a\"") && !error.description.contains("frequency"))
        }
    }

    @Test("one job type under two cadences boots")
    func sameJobTwoSchedules() async throws {
        try await withApp { app in
            app.cumulus.queue.recurring = [
                .weekly(on: .monday, hour: 8, DigestJob(frequency: "weekly")),
                .monthly(on: 1, hour: 8, DigestJob(frequency: "monthly")),
            ]
            try await app.asyncBoot()
        }
    }

    @Test("a daily schedule boots beside a weekly one for the same job type")
    func dailyBootsBesideOtherCadences() async throws {
        try await withApp { app in
            app.cumulus.queue.recurring = [
                .daily(hour: 3, DigestJob(frequency: "daily")),
                .weekly(on: .monday, hour: 3, DigestJob(frequency: "weekly")),
                .daily(hour: 3, minute: 30, DigestJob(frequency: "later")),
            ]
            try await app.asyncBoot()
        }
    }

    @Test("two daily schedules with the same job type and time are refused at boot")
    func duplicateDailyIsRefusedAtBoot() async throws {
        try await withApp { app in
            app.cumulus.queue.recurring = [
                .daily(hour: 3, DigestJob(frequency: "a")),
                .daily(hour: 3, minute: 0, DigestJob(frequency: "b")),
            ]
            let error = try await #require(throws: QueueError.self) { try await app.asyncBoot() }
            let type = String(reflecting: DigestJob.self)
            #expect(
                error
                    == .duplicateSchedule(
                        key: "DigestJob daily 03:00", first: "recurring[0] \(type)",
                        second: "recurring[1] \(type)"))
        }
    }

    @Test("a scheduled type is registered by being scheduled, and may also be listed")
    func scheduledTypeIsRegistered() async throws {
        try await withApp { app in
            app.cumulus.queue.recurring = [.everyMinute(TickJob())]
            #expect(app.cumulus.queue.jobs.isEmpty)
            let found = try #require(app.cumulus.queue.registeredType(named: "TickJob"))
            #expect(ObjectIdentifier(found) == ObjectIdentifier(TickJob.self))
            #expect(
                app.cumulus.frameworkModels.contains {
                    ObjectIdentifier($0) == ObjectIdentifier(JobRecord.self)
                })
            try await app.asyncBoot()
        }
        try await withApp { app in
            app.cumulus.queue.jobs = [TickJob.self]
            app.cumulus.queue.recurring = [.everyMinute(TickJob())]
            try await app.asyncBoot()
        }
        try await withApp { app in
            app.cumulus.queue.jobs = [Elsewhere.TickJob.self]
            app.cumulus.queue.recurring = [.everyMinute(TickJob())]
            let error = try await #require(throws: QueueError.self) { try await app.asyncBoot() }
            #expect(
                error
                    == .duplicateName(
                        name: "TickJob", first: String(reflecting: Elsewhere.TickJob.self),
                        second: String(reflecting: TickJob.self)))
        }
    }
}
