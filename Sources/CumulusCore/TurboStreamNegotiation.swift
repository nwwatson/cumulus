import Vapor

extension HTTPMediaType {
    /// `text/vnd.turbo-stream.html; charset=utf-8`, the content type of a
    /// Turbo Stream answer (ADR 0063 decision 7), so a request test can
    /// write `#expect(res.headers.contentType == .turboStream)`.
    ///
    /// Rails analogue: turbo-rails' `Mime[:turbo_stream]`. Vapor's `==`
    /// ignores parameters; compare the raw header to check the charset.
    public static let turboStream = HTTPMediaType(
        type: "text", subType: "vnd.turbo-stream.html", parameters: ["charset": "utf-8"])
}

extension Request {
    /// Whether some `Accept` entry is exactly `text/vnd.turbo-stream.html`,
    /// ignoring case, with no `q` or a `q` above 0 — what Turbo adds to every
    /// non-GET form submission (ADR 0063 decision 2). Wildcards (`*/*`,
    /// `text/*`) do not count.
    ///
    /// It compares the type and subtype itself: `HTTPMediaType`'s `==`
    /// treats `*` as a wildcard. Internal on purpose: no action branches on
    /// the request kind; `FormOutcome.stream` does.
    var acceptsTurboStream: Bool {
        headers.accept.contains { entry in
            entry.mediaType.type.caseInsensitiveCompare("text") == .orderedSame
                && entry.mediaType.subType.caseInsensitiveCompare("vnd.turbo-stream.html") == .orderedSame
                && entry.q.map { $0 > 0 } ?? true
        }
    }
}
