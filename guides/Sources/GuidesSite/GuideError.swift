/// A fault in a guide's Markdown, printed `file:line: error: message` so an
/// editor can jump to it.
public struct GuideError: Error, Equatable, CustomStringConvertible {
    public let file: String
    public let line: Int
    public let message: String

    public var description: String { "\(file):\(line): error: \(message)" }
}
