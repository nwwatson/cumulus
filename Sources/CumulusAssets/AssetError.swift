/// What the asset pipeline can fail with (ADR 0011).
///
/// Rails analogue: Propshaft's errors — though a duplicate logical path is an
/// error here, where Propshaft lets the first load path win.
public enum AssetError: Error, Equatable, CustomStringConvertible {
    /// Two files in different load paths share one logical path (ADR 0011
    /// decision 2, step 2). `first` and `second` are app-relative paths.
    case duplicateLogicalPath(logicalPath: String, first: String, second: String)

    /// There is no manifest where production expects one.
    case manifestMissing(path: String)

    /// The manifest exists but is not a JSON object of strings.
    case manifestUnreadable(path: String, reason: String)

    public var description: String {
        switch self {
        case .duplicateLogicalPath(let logicalPath, let first, let second):
            "two assets have the logical path \"\(logicalPath)\": \(first) and \(second) — rename one"
        case .manifestMissing(let path):
            "no asset manifest at \(path) — run App assets build"
        case .manifestUnreadable(let path, let reason):
            "the asset manifest at \(path) is unreadable (\(reason)) — run App assets build"
        }
    }
}
