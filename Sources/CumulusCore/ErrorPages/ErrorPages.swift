import Vapor

extension Application.Cumulus {
    /// Answers errors with `<directory>/<status>.html` (`404.html`,
    /// `422.html`, `500.html`) as `text/html`, unless the request's `Accept`
    /// ranks `application/json` above `text/html`, which gets Vapor's JSON
    /// error body as before (ADR 0039).
    ///
    /// ```swift
    /// app.cumulus.errorPages(in: app.directory.workingDirectory + "public/")
    /// ```
    ///
    /// Rails analogue: `ActionDispatch::PublicExceptions`, which serves
    /// `public/404.html` for an HTML request.
    ///
    /// - The page is read on each error, so an edit shows without a restart.
    ///   With no file for the status, a built-in page names the status and
    ///   its reason phrase.
    /// - The status and the error's headers are kept. Only statuses of 400
    ///   and above get a page; a thrown redirect is untouched.
    /// - The page never shows the error's message, with one exception: a debug
    ///   build in the `development` environment answers a 500 or a 400 with a
    ///   page naming the error, the request and, when the error carries it, the
    ///   file and line (ADR 0107). Rails analogue:
    ///   `ActionDispatch::DebugExceptions`, without the backtrace, which a
    ///   Swift error does not record. The error is logged as Vapor's
    ///   `ErrorMiddleware` logs it, in every environment.
    ///
    /// It replaces each `ErrorMiddleware` in `app.middleware` at the same
    /// position, so middleware outside it (signed cookies, ADR 0029) stays
    /// outside it. With none left (the list was replaced wholesale) it is
    /// inserted at `.beginning`. Calling it again replaces the first call.
    public func errorPages(in directory: String) {
        let replacement = ErrorPagesMiddleware(directory: directory, environment: application.environment)
        var rebuilt = Middlewares()
        var replaced = false
        for middleware in application.middleware.resolve() {
            if middleware is ErrorMiddleware || middleware is ErrorPagesMiddleware {
                rebuilt.use(replacement)
                replaced = true
            } else {
                rebuilt.use(middleware)
            }
        }
        if !replaced { rebuilt.use(replacement, at: .beginning) }
        application.middleware = rebuilt
    }
}

/// The middleware ``Application/Cumulus/errorPages(in:)`` installs in place
/// of Vapor's `ErrorMiddleware` (ADR 0039).
struct ErrorPagesMiddleware: AsyncMiddleware {
    /// Where `<status>.html` is looked up, ending in `/`.
    let directory: String
    /// Whether a 500 or a 400 shows its cause (ADR 0107).
    let showsCause: Bool
    /// Vapor's own error handling: it logs the error and builds the status,
    /// headers and JSON body this middleware starts from.
    private let vapor: ErrorMiddleware

    init(directory: String, environment: Environment) {
        self.directory = directory.hasSuffix("/") ? directory : directory + "/"
        self.showsCause = Self.showsCause(in: environment, isDebugBuild: !environment.isRelease)
        self.vapor = ErrorMiddleware.default(environment: environment)
    }

    /// Only a debug build, and only in `development`: a release build started
    /// there by mistake stays silent, and a test sees what a visitor does.
    static func showsCause(in environment: Environment, isDebugBuild: Bool) -> Bool {
        isDebugBuild && environment == .development
    }

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let error: any Error
        do {
            return try await next.respond(to: request)
        } catch let thrown {
            error = thrown
        }
        let response = try await vapor.respond(to: request, chainingTo: Failing(error: error)).get()
        guard response.status.code >= 400, Self.prefersHTML(request.headers.accept) else {
            return response
        }
        var headers = response.headers
        headers.remove(name: .contentLength)
        headers.contentType = .html
        let body: String
        if showsCause, response.status == .internalServerError || response.status == .badRequest {
            // It changes with each error, and quotes the request.
            headers.replaceOrAdd(name: .cacheControl, value: "no-store")
            body = Self.causePage(for: error, status: response.status, request: request)
        } else {
            body = await page(for: response.status, request: request)
        }
        return Response(status: response.status, headers: headers, body: .init(string: body))
    }

    /// `<directory>/<code>.html`, or the built-in page when it cannot be read.
    private func page(for status: HTTPResponseStatus, request: Request) async -> String {
        let path = directory + "\(status.code).html"
        guard FileManager.default.fileExists(atPath: path),
            let buffer = try? await request.fileio.collectFile(at: path)
        else { return Self.builtInPage(for: status) }
        return String(buffer: buffer)
    }

    /// The page for a status with no file: its code and reason phrase.
    static func builtInPage(for status: HTTPResponseStatus) -> String {
        let title = escape("\(status.code) \(status.reasonPhrase)")
        return """
            <!DOCTYPE html>
            <html lang="en">
            <head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>\(title)</title></head>
            <body><h1>\(title)</h1></body>
            </html>

            """
    }

    /// The development page: the status, the error's type and text, the
    /// request line and the error's own file and line, all escaped (ADR 0107).
    static func causePage(for error: any Error, status: HTTPResponseStatus, request: Request) -> String {
        let title = escape("\(status.code) \(status.reasonPhrase)")
        let text = (error as? any AbortError)?.reason ?? String(describing: error)
        let cause = escape("\(String(describing: type(of: error))): \(text)")
        let line = escape("\(request.method.rawValue) \(request.url.string)")
        // Only a source the error recorded: Vapor's fallback names the
        // middleware that caught it.
        let source = (error as? any DebuggableError)?.source
        let place = source.map { "\n<p><code>\(escape("\($0.file):\($0.line)"))</code></p>" } ?? ""
        return """
            <!DOCTYPE html>
            <html lang="en">
            <head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>\(title)</title>
            <style>body{font:16px/1.5 system-ui,sans-serif;margin:2rem auto;max-width:50rem;padding:0 1rem}pre{background:#f4f4f5;color:#18181b;padding:1rem;white-space:pre-wrap;overflow-wrap:anywhere}</style></head>
            <body><h1>\(title)</h1>
            <pre>\(cause)</pre>
            <p><code>\(line)</code></p>\(place)
            <p>The full log entry is in the terminal running the app.</p>
            <p>This page appears only in development. Visitors see <code>public/\(status.code).html</code>.</p>
            </body>
            </html>

            """
    }

    /// HTML unless `accept` ranks `application/json` strictly above
    /// `text/html`. An empty `Accept` prefers HTML.
    static func prefersHTML(_ accept: [HTTPMediaTypePreference]) -> Bool {
        guard !accept.isEmpty else { return true }
        return quality(of: .json, in: accept) <= quality(of: .html, in: accept)
    }

    /// The highest q-value in `accept` whose range covers `type`
    /// (exact, `type/*` or `*/*`); 0 when none does.
    private static func quality(of type: HTTPMediaType, in accept: [HTTPMediaTypePreference]) -> Double {
        accept.reduce(0) { best, preference in
            let range = preference.mediaType
            let covers =
                (range.type == "*" && range.subType == "*")
                || (range.type == type.type && (range.subType == "*" || range.subType == type.subType))
            return covers ? max(best, preference.q ?? 1) : best
        }
    }

    /// `text` with HTML's five special characters escaped.
    private static func escape(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            case "'": escaped += "&#39;"
            default: escaped.append(character)
            }
        }
        return escaped
    }
}

/// A responder that fails with `error`, so Vapor's `ErrorMiddleware` can turn
/// an error this middleware caught into its response.
private struct Failing: Responder {
    let error: any Error

    func respond(to request: Request) -> EventLoopFuture<Response> {
        request.eventLoop.makeFailedFuture(error)
    }
}
