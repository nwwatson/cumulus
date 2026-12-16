import CumulusCore
import Testing
import Vapor
import VaporTesting

@testable import CumulusMail

/// `.file(directory:)` (ADR 0042 decision 7): one `.eml` file per mail.
@Suite("File delivery")
struct FileDeliveryTests {
    /// 2026-12-09 15:30:45.123 UTC.
    static let instant = Date(timeIntervalSince1970: 1_796_830_245.123)
    static let stamp = "20261209T153045.123Z"

    static func fixedClock() -> FileDelivery {
        FileDelivery(directory: "unused", now: { instant })
    }

    /// The names in `directory`, sorted.
    func names(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    func read(_ name: String, in directory: URL) throws -> String {
        try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
    }

    func app(
        writingTo directory: URL, _ test: (Application) async throws -> Void
    ) async throws {
        try await withBareMailApp { app in
            app.cumulus.mail.delivery = FileDelivery(directory: directory.path, now: { Self.instant })
            try await test(app)
        }
    }

    @Test("a mail is written to a file in a directory that did not exist")
    func fileDeliveryWritesMessage() async throws {
        try await withTemporaryPath { root in
            let directory = root.appendingPathComponent("a/b/mail")
            try await app(writingTo: directory) { app in
                try await greeting(subject: "Hello").deliverNow(on: app.cumulus.mail)
            }
            #expect(try names(in: directory) == ["\(Self.stamp)-reader@example.com.eml"])
            let eml = try read("\(Self.stamp)-reader@example.com.eml", in: directory)
            #expect(eml.contains("From: \"Example News\" <news@example.com>\r\n"))
            #expect(eml.contains("To: reader@example.com\r\n"))
            #expect(eml.contains("Subject: Hello\r\n"))
            #expect(eml.contains("MIME-Version: 1.0\r\n"))
            let boundary = try #require(
                eml.range(of: "Content-Type: multipart/alternative; boundary=\"")
                    .flatMap { range in
                        eml[range.upperBound...].firstIndex(of: "\"").map {
                            String(eml[range.upperBound..<$0])
                        }
                    })
            let text = try #require(eml.range(of: "Hello, Ada!\r\n"))
            let html = try #require(eml.range(of: "<p>Hello, Ada!</p>"))
            #expect(text.lowerBound < html.lowerBound)
            #expect(eml.hasSuffix("--\(boundary)--\r\n"))
            let bytes = Array(eml.utf8)
            for (index, byte) in bytes.enumerated() where byte == 0x0A {
                #expect(index > 0 && bytes[index - 1] == 0x0D, "a lone LF at \(index)")
            }
        }
    }

    @Test("the one-click unsubscribe pair is written when set, and only then")
    func listUnsubscribeHeadersAreWritten() async throws {
        try await withTemporaryPath { directory in
            try await app(writingTo: directory) { app in
                try await greeting(to: "with@example.com", listUnsubscribe: "https://example.com/u")
                    .deliverNow(on: app.cumulus.mail)
                try await greeting(to: "without@example.com").deliverNow(on: app.cumulus.mail)
            }
            let with = try read("\(Self.stamp)-with@example.com.eml", in: directory)
            #expect(with.contains("List-Unsubscribe: <https://example.com/u>\r\n"))
            #expect(with.contains("List-Unsubscribe-Post: List-Unsubscribe=One-Click\r\n"))
            let without = try read("\(Self.stamp)-without@example.com.eml", in: directory)
            #expect(!without.contains("List-Unsubscribe"))
        }
    }

    @Test("two mails in the same millisecond get two files")
    func sameMillisecondGetsTwoFiles() async throws {
        try await withTemporaryPath { directory in
            try await app(writingTo: directory) { app in
                try await greeting(subject: "First").deliverNow(on: app.cumulus.mail)
                try await greeting(subject: "Second").deliverNow(on: app.cumulus.mail)
            }
            #expect(
                try names(in: directory) == [
                    "\(Self.stamp)-reader@example.com-2.eml", "\(Self.stamp)-reader@example.com.eml",
                ])
            #expect(
                try read("\(Self.stamp)-reader@example.com.eml", in: directory).contains("Subject: First"))
            #expect(
                try read("\(Self.stamp)-reader@example.com-2.eml", in: directory).contains("Subject: Second"))
        }
    }

    @Test("concurrent deliveries to one recipient each get their own file")
    func concurrentDeliveriesGetDistinctFiles() async throws {
        try await withTemporaryPath { directory in
            try await app(writingTo: directory) { app in
                let service = app.cumulus.mail
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for number in 0..<20 {
                        group.addTask {
                            try await greeting(subject: "Mail \(number)").deliverNow(on: service)
                        }
                    }
                    try await group.waitForAll()
                }
            }
            let files = try names(in: directory)
            #expect(files.count == 20)
            var subjects = Set<String>()
            for file in files {
                let eml = try read(file, in: directory)
                let line = try #require(eml.split(separator: "\r\n").first { $0.hasPrefix("Subject: ") })
                subjects.insert(String(line))
            }
            #expect(subjects.count == 20)
        }
    }

    @Test("a directory that cannot be written throws notWritten naming it")
    func unwritableDirectoryThrowsNotWritten() async throws {
        try await withTemporaryPath { root in
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let blocker = root.appendingPathComponent("a-file")
            try Data("x".utf8).write(to: blocker)
            let directory = blocker.appendingPathComponent("mail").path
            try await withBareMailApp { app in
                app.cumulus.mail.delivery = .file(directory: directory)
                do throws(MailDeliveryError) {
                    try await greeting().deliverNow(on: app.cumulus.mail)
                    Issue.record("expected notWritten")
                } catch {
                    guard case .notWritten(let path, _) = error else {
                        Issue.record("expected notWritten, got \(error)")
                        return
                    }
                    #expect(path == URL(fileURLWithPath: directory).path)
                    #expect(error.description.contains(path))
                }
            }
        }
    }

    /// Root writes into a read-only directory, so the write branch can only
    /// fail for an unprivileged user.
    @Test(
        "a read-only directory that exists throws notWritten naming the file",
        .enabled(if: getuid() != 0, "root ignores directory permissions"))
    func readOnlyDirectoryThrowsNotWrittenForTheFile() async throws {
        try await withTemporaryPath { directory in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o555], ofItemAtPath: directory.path)
            defer {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o755], ofItemAtPath: directory.path)
            }
            try await app(writingTo: directory) { app in
                do throws(MailDeliveryError) {
                    try await greeting().deliverNow(on: app.cumulus.mail)
                    Issue.record("expected notWritten")
                } catch {
                    guard case .notWritten(let path, _) = error else {
                        Issue.record("expected notWritten, got \(error)")
                        return
                    }
                    #expect(
                        path
                            == directory.appendingPathComponent(
                                "\(Self.stamp)-reader@example.com.eml"
                            ).path)
                }
            }
            #expect(try names(in: directory).isEmpty)
        }
    }

    @Test("a millisecond with every file name taken throws notWritten, not a loop")
    func exhaustedNamesThrowNotWritten() async throws {
        try await withTemporaryPath { directory in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let stem = "\(Self.stamp)-reader@example.com"
            for attempt in 1...1000 {
                let name = attempt == 1 ? "\(stem).eml" : "\(stem)-\(attempt).eml"
                try Data().write(to: directory.appendingPathComponent(name))
            }
            try await app(writingTo: directory) { app in
                do throws(MailDeliveryError) {
                    try await greeting().deliverNow(on: app.cumulus.mail)
                    Issue.record("expected notWritten")
                } catch {
                    guard case .notWritten(let path, let reason) = error else {
                        Issue.record("expected notWritten, got \(error)")
                        return
                    }
                    #expect(path == directory.appendingPathComponent("\(stem)-1000.eml").path)
                    #expect(reason.contains("1000"))
                }
            }
            #expect(try names(in: directory).count == 1000)
        }
    }

    @Test("a recipient cannot name a path outside the directory")
    func recipientCannotEscapeTheDirectory() async throws {
        try await withTemporaryPath { root in
            let directory = root.appendingPathComponent("mail")
            try await app(writingTo: directory) { app in
                try await greeting(to: "../../escape@example.com").deliverNow(on: app.cumulus.mail)
                try await greeting(to: "a/b@example.com").deliverNow(on: app.cumulus.mail)
            }
            #expect(try names(in: root) == ["mail"])
            let files = try names(in: directory)
            #expect(files.count == 2)
            for file in files {
                #expect(!file.contains("/"))
                var isDirectory: ObjCBool = true
                #expect(
                    FileManager.default.fileExists(
                        atPath: directory.appendingPathComponent(file).path, isDirectory: &isDirectory))
                #expect(!isDirectory.boolValue)
            }
        }
    }

    /// The text of the RFC 2047 words in `line`, decoded and joined.
    func decoded(_ line: String) throws -> String {
        var result = ""
        for word in line.replacingOccurrences(of: "\r\n ", with: " ").split(separator: " ")
        where word.hasPrefix("=?UTF-8?B?") {
            #expect(word.count <= 75)
            let base64 = word.dropFirst("=?UTF-8?B?".count).dropLast(2)
            result += String(decoding: try #require(Data(base64Encoded: String(base64))), as: UTF8.self)
        }
        return result
    }

    @Test("non-ASCII subjects and names are written as RFC 2047 words")
    func nonASCIIHeadersAreEncoded() throws {
        let subject = "Weekly digest — café"
        let from = EmailAddress("news@example.com", name: "Éditions")
        let eml = FileDelivery.compose(
            greeting(subject: subject), from: from, date: Self.instant, boundary: "b")
        let lines = eml.components(separatedBy: "\r\n")
        let subjectLine = try #require(lines.first { $0.hasPrefix("Subject: ") })
        let fromLine = try #require(lines.first { $0.hasPrefix("From: ") })
        #expect(subjectLine.utf8.allSatisfy { $0 < 0x80 })
        #expect(fromLine.utf8.allSatisfy { $0 < 0x80 })
        #expect(try decoded(String(subjectLine.dropFirst("Subject: ".count))) == subject)
        #expect(try decoded(String(fromLine.dropFirst("From: ".count))) == "Éditions")
        #expect(fromLine.hasSuffix(" <news@example.com>"))

        let long = String(repeating: "é", count: 60)
        let folded = FileDelivery.encodedWords(long)
        let words = folded.components(separatedBy: "\r\n ")
        #expect(words.count > 1)
        #expect(words.allSatisfy { $0.count <= 75 })
        #expect(try decoded(folded) == long)
    }

    @Test("a display name with quotes is a quoted string with the quotes escaped")
    func quotedDisplayName() {
        let name = EmailAddress("ada@example.com", name: "Ada \"the first\" Lovelace")
        #expect(FileDelivery.mailbox(name) == "\"Ada \\\"the first\\\" Lovelace\" <ada@example.com>")
        #expect(FileDelivery.mailbox(EmailAddress("ada@example.com")) == "ada@example.com")
    }

    @Test("bodies are written as they were rendered, with CRLF line endings")
    func bodiesAreWrittenVerbatim() {
        let mail = linkMail(
            html: "<a href=\"x?a=1&amp;b=2\">é</a>", text: "go: ?token=a=b é\nsecond\r\nthird\rfourth")
        let eml = FileDelivery.compose(
            mail, from: EmailAddress("news@example.com"), date: Self.instant, boundary: "b")
        #expect(eml.contains("<a href=\"x?a=1&amp;b=2\">é</a>"))
        #expect(eml.contains("go: ?token=a=b é\r\nsecond\r\nthird\r\nfourth\r\n"))
        #expect(!eml.contains("=3D"))
        #expect(!eml.contains("base64"))
        let bytes = Array(eml.utf8)
        for (index, byte) in bytes.enumerated() where byte == 0x0A {
            #expect(index > 0 && bytes[index - 1] == 0x0D)
        }
        for (index, byte) in bytes.enumerated() where byte == 0x0D {
            #expect(index + 1 < bytes.count && bytes[index + 1] == 0x0A)
        }
    }

    @Test(".file(directory:) makes a FileDelivery named from the real clock")
    func dotFileFactoryIsFileDelivery() async throws {
        try await withTemporaryPath { directory in
            try await withBareMailApp { app in
                app.cumulus.mail.delivery = .file(directory: directory.path)
                #expect(app.cumulus.mail.delivery is FileDelivery)
                try await greeting().deliverNow(on: app.cumulus.mail)
            }
            let file = try #require(try names(in: directory).first)
            #expect(file.wholeMatch(of: /\d{8}T\d{6}\.\d{3}Z-reader@example\.com\.eml/) != nil)
        }
    }

    @Test("metadata and tracking are not written")
    func metadataAndTrackingAreNotWritten() {
        let plain = linkMail(html: "<p>Hi</p>", text: "Hi\n", subject: "Hello", listUnsubscribe: nil)
        var marked = plain
        marked.metadata = ["newsletter_id": "marker-370"]
        marked.tracking = [.opens, .clicks]
        let from = EmailAddress("news@example.com")
        let expected = FileDelivery.compose(plain, from: from, date: Self.instant, boundary: "BOUNDARY")
        let eml = FileDelivery.compose(marked, from: from, date: Self.instant, boundary: "BOUNDARY")
        #expect(eml == expected)
        #expect(!eml.contains("marker-370"))
        #expect(!eml.contains("newsletter_id"))
    }

    @Test("the whole message, pinned")
    func wholeMessage() {
        let mail = linkMail(
            html: "<p>Hi</p>", text: "Hi\n", subject: "Hello", listUnsubscribe: "https://example.com/u")
        let eml = FileDelivery.compose(
            mail, from: EmailAddress("news@example.com", name: "Example News"), date: Self.instant,
            boundary: "BOUNDARY")
        #expect(
            eml
                == [
                    "From: \"Example News\" <news@example.com>",
                    "To: reader@example.com",
                    "Subject: Hello",
                    "Date: Wed, 09 Dec 2026 15:30:45 +0000",
                    "MIME-Version: 1.0",
                    "List-Unsubscribe: <https://example.com/u>",
                    "List-Unsubscribe-Post: List-Unsubscribe=One-Click",
                    "Content-Type: multipart/alternative; boundary=\"BOUNDARY\"",
                    "",
                    "--BOUNDARY",
                    "Content-Type: text/plain; charset=utf-8",
                    "Content-Transfer-Encoding: 8bit",
                    "",
                    "Hi",
                    "",
                    "--BOUNDARY",
                    "Content-Type: text/html; charset=utf-8",
                    "Content-Transfer-Encoding: 8bit",
                    "",
                    "<p>Hi</p>",
                    "--BOUNDARY--",
                    "",
                ].joined(separator: "\r\n"))
    }
}
