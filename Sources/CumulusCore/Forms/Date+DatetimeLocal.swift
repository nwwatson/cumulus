import Foundation

extension Date {
    /// The date as the value of an `<input type="datetime-local">`: UTC,
    /// written `yyyy-MM-dd'T'HH:mm:ss` (ADR 0028 decision 5).
    ///
    /// Rails analogue: the value `f.datetime_local_field :published_at`
    /// writes. Rails builds the tag; here the template writes it and takes
    /// only the value:
    ///
    /// ```html
    /// <input type="datetime-local" step="1" name="publishedAt"
    ///        value={ post.publishedAt?.datetimeLocal }>
    /// ```
    ///
    /// - `step="1"` is needed: without it a browser hides the seconds and
    ///   submits the value without them, so every edit would drop them.
    /// - The value is UTC, not the visitor's time zone, and `req.form` reads
    ///   it back as UTC, so a form that is opened and saved unchanged keeps
    ///   the instant. Fractions of a second are dropped (toward the earlier
    ///   second) and are lost on save.
    /// - A year outside 1…9999 is written with as many digits as it has (a
    ///   year before the common era with a leading `-`) and does not read
    ///   back: `req.form` wants exactly four digits.
    /// - A template sees this helper when any file in the app imports
    ///   CumulusCore, which every app with a controller does.
    public var datetimeLocal: String {
        let calendar = FormDecoder.utc
        let parts = calendar.dateComponents([.era, .year, .month, .day, .hour, .minute, .second], from: self)
        var year = parts.year ?? 0
        if parts.era == 0 { year = 1 - year }
        func padded(_ value: Int, _ width: Int) -> String {
            let digits = String(abs(value))
            let sign = value < 0 ? "-" : ""
            return sign + String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        return padded(year, 4) + "-" + padded(parts.month ?? 0, 2) + "-" + padded(parts.day ?? 0, 2) + "T"
            + padded(parts.hour ?? 0, 2) + ":" + padded(parts.minute ?? 0, 2) + ":"
            + padded(parts.second ?? 0, 2)
    }

    /// The date as the value of an `<input type="date">`: its UTC day,
    /// written `yyyy-MM-dd` (ADR 0058 decision 2).
    ///
    /// Rails analogue: the value `f.date_field :subscribed_after` writes.
    ///
    /// ```html
    /// <input type="date" name="subscribedAfter" value={ segment.subscribedAfter?.dateValue }>
    /// ```
    ///
    /// `req.form` reads the value back as midnight UTC on that day, so a
    /// date at midnight UTC survives a form opened and saved unchanged; any
    /// other time of day is lost on save. A year outside 1…9999 is written as
    /// ``datetimeLocal`` writes it and does not read back.
    public var dateValue: String {
        let value = datetimeLocal
        return String(value[..<(value.lastIndex(of: "T") ?? value.endIndex)])
    }
}
