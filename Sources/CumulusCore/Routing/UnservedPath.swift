import Logging

/// Reports a path helper called for a route its resource does not serve,
/// such as `newPath()` with no `new`: the link will be a 404.
///
/// Logged and not asserted (ADR 0108 decision 5): the caller is usually a
/// template rendering a page, and one bad link must not end a process that
/// serves other requests.
enum UnservedPath {
    /// Where the message goes; a test sets its own.
    @TaskLocal static var log: @Sendable (String) -> Void = { message in
        Logger(label: "codes.vapor.application").error("\(message)")
    }

    /// `file` and `line` are the resource's declaration.
    static func report(_ problem: String, file: String, line: Int) {
        log("\(problem) (declared at \(file):\(line)); the link is a 404")
    }
}
