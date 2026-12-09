import Foundation
import Vapor

/// Writes each mail to a file in a directory and sends nothing, so a
/// developer can open the file and read a sign-in link without a mail
/// provider (ADR 0042 decision 7; naming and encoding in ADR 0045).
///
/// Rails analogue: `delivery_method :file` (`config.action_mailer.file_settings`).
/// It diverges on purpose: one RFC 5322 `multipart/alternative` file per mail,
/// named `<UTC timestamp>-<recipient>.eml`, that a desktop mail client opens;
/// Rails writes one mbox-style file per recipient.
///
/// The recipient is typed by a stranger in many apps, so the name keeps only
/// ASCII letters, digits and `. _ - + @` of it (the rest becomes `_`), and a
/// `-2`, `-3`, ... suffix is added when two mails land in the same
/// millisecond. Bodies are written 8-bit, not quoted-printable, so a link in
/// the file reads as it was sent.
///
/// Made with ``MailDelivery/file(directory:)``.
public struct FileDelivery: MailDelivery {
    let directory: String

    /// The clock, `package` so a test can hold it still.
    package let now: @Sendable () -> Date

    package init(directory: String, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.now = now
    }

    public func deliver(_ mail: Mail, from: EmailAddress, client: any Client, logger: Logger)
        async throws(MailDeliveryError)
    {
        // The file I/O is synchronous inside this async function: a few
        // kilobytes in development, where blocking one cooperative thread
        // for that long is fine. This is not a production path.
        let root = URL(fileURLWithPath: directory)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            throw .notWritten(path: root.path, reason: error.localizedDescription)
        }

        let date = now()
        let boundary = "cumulus-\(UUID().uuidString)"
        let contents = Data(Self.compose(mail, from: from, date: date, boundary: boundary).utf8)
        let stem = "\(Self.timestamp(date))-\(Self.fileNameComponent(of: mail.to.address))"

        // An exclusive create, not a counter in memory, is what gives two
        // tasks (or two processes) two files.
        let attempts = 1000
        var file = root.appendingPathComponent("\(stem).eml")
        for attempt in 1...attempts {
            file = root.appendingPathComponent(attempt == 1 ? "\(stem).eml" : "\(stem)-\(attempt).eml")
            do {
                try contents.write(to: file, options: .withoutOverwriting)
                return
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            } catch {
                throw .notWritten(path: file.path, reason: error.localizedDescription)
            }
        }
        throw .notWritten(
            path: file.path, reason: "\(attempts) files already exist for this recipient and millisecond")
    }

    // MARK: File name

    /// `yyyyMMdd'T'HHmmss.SSS'Z'` in UTC, from whole milliseconds. Not a
    /// `DateFormatter` (not `Sendable`, locale-dependent) and not
    /// `.nanosecond` (it rounds `.123` to `.122`).
    static func timestamp(_ date: Date) -> String {
        let (seconds, milliseconds) = split(date)
        let c = utcCalendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: seconds)
        return pad(c.year!, 4) + pad(c.month!, 2) + pad(c.day!, 2) + "T" + pad(c.hour!, 2)
            + pad(c.minute!, 2) + pad(c.second!, 2) + "." + pad(milliseconds, 3) + "Z"
    }

    /// `address` with every scalar outside ASCII letters, digits and
    /// `. _ - + @` replaced by `_`, cut to 64 characters. The name starts with
    /// the timestamp, so `..` cannot form a path component and `/` is gone.
    static func fileNameComponent(of address: String) -> String {
        let kept = address.unicodeScalars.map { scalar -> Character in
            switch scalar {
            case "a"..."z", "A"..."Z", "0"..."9", ".", "_", "-", "+", "@": Character(scalar)
            default: "_"
            }
        }
        return String(kept.prefix(64))
    }

    // MARK: Message

    /// The whole message: CRLF line endings, `text/plain` before `text/html`
    /// (the preferred alternative last, RFC 2046 section 5.1.4). No
    /// `Message-ID`, `Bcc` or attachments: the file is read, not sent over
    /// SMTP.
    static func compose(_ mail: Mail, from: EmailAddress, date: Date, boundary: String) -> String {
        var lines = [
            "From: \(mailbox(from))",
            "To: \(mailbox(mail.to))",
            "Subject: \(encodedWords(mail.subject))",
            "Date: \(rfc5322(date))",
            "MIME-Version: 1.0",
        ]
        for header in mail.headers { lines.append("\(header.name): \(header.value)") }
        lines.append("Content-Type: multipart/alternative; boundary=\"\(boundary)\"")
        lines.append("")
        for (type, body) in [("text/plain", mail.text), ("text/html", mail.html)] {
            lines.append("--\(boundary)")
            lines.append("Content-Type: \(type); charset=utf-8")
            lines.append("Content-Transfer-Encoding: 8bit")
            lines.append("")
            lines.append(crlf(body))
        }
        lines.append("--\(boundary)--")
        lines.append("")
        return lines.joined(separator: "\r\n")
    }

    /// No name: the bare address. An ASCII name: a quoted string. Any other:
    /// RFC 2047 encoded words.
    static func mailbox(_ address: EmailAddress) -> String {
        guard let name = address.name, !name.isEmpty else { return address.address }
        if name.unicodeScalars.allSatisfy(\.isASCII) {
            var quoted = ""
            for character in name.unicodeScalars {
                if character == "\\" || character == "\"" { quoted.append("\\") }
                quoted.unicodeScalars.append(character)
            }
            return "\"\(quoted)\" <\(address.address)>"
        }
        return "\(encodedWords(name)) <\(address.address)>"
    }

    /// `value` verbatim when ASCII, else `=?UTF-8?B?...?=` words of at most
    /// 45 UTF-8 bytes (a 72-character word, under RFC 2047's 75), never split
    /// inside a scalar, joined by CRLF and one space.
    static func encodedWords(_ value: String) -> String {
        if value.unicodeScalars.allSatisfy(\.isASCII) { return value }
        var words: [String] = []
        var chunk = ""
        var chunkBytes = 0
        func flush() {
            guard !chunk.isEmpty else { return }
            words.append("=?UTF-8?B?\(Data(chunk.utf8).base64EncodedString())?=")
            chunk = ""
            chunkBytes = 0
        }
        for scalar in value.unicodeScalars {
            let size = String(scalar).utf8.count
            if chunkBytes + size > 45 { flush() }
            chunk.unicodeScalars.append(scalar)
            chunkBytes += size
        }
        flush()
        return words.joined(separator: "\r\n ")
    }

    /// `text` with every line ending (`\r\n`, lone `\n`, lone `\r`) as CRLF.
    /// Scans scalars: `"\r\n"` is one `Character`.
    static func crlf(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var previousWasCR = false
        for scalar in text.unicodeScalars {
            if scalar == "\n" {
                if previousWasCR { out.append("\n") } else { out.append(contentsOf: "\r\n".unicodeScalars) }
                previousWasCR = false
            } else {
                if previousWasCR { out.append("\n") }
                if scalar == "\r" {
                    out.append("\r")
                    previousWasCR = true
                } else {
                    out.append(scalar)
                    previousWasCR = false
                }
            }
        }
        if previousWasCR { out.append("\n") }
        return String(out)
    }

    /// `Wed, 09 Dec 2026 15:30:45 +0000`, English names, always UTC.
    static func rfc5322(_ date: Date) -> String {
        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let months = [
            "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
        ]
        let c = utcCalendar.dateComponents(
            [.year, .month, .day, .weekday, .hour, .minute, .second], from: split(date).seconds)
        return "\(weekdays[c.weekday! - 1]), \(pad(c.day!, 2)) \(months[c.month! - 1]) \(pad(c.year!, 4)) "
            + "\(pad(c.hour!, 2)):\(pad(c.minute!, 2)):\(pad(c.second!, 2)) +0000"
    }

    // MARK: Helpers

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// The whole second and the milliseconds within it, rounding down.
    private static func split(_ date: Date) -> (seconds: Date, milliseconds: Int) {
        let total = Int((date.timeIntervalSince1970 * 1000).rounded(.down))
        let (whole, remainder) = total.quotientAndRemainder(dividingBy: 1000)
        let adjusted = remainder < 0 ? (whole - 1, remainder + 1000) : (whole, remainder)
        return (Date(timeIntervalSince1970: Double(adjusted.0)), adjusted.1)
    }

    private static func pad(_ value: Int, _ width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
}

extension MailDelivery where Self == FileDelivery {
    /// ``FileDelivery``: write each mail to `directory` as an `.eml` file and
    /// send nothing. The directory is created if it is missing; a relative
    /// path resolves against the process's working directory (the app root
    /// under `cumulus dev`).
    ///
    /// The files may hold live sign-in links, so keep the directory out of
    /// version control (`cumulus new` ignores `tmp/mail/`).
    ///
    /// Rails analogue: `delivery_method :file`.
    public static func file(directory: String) -> FileDelivery {
        FileDelivery(directory: directory)
    }
}
