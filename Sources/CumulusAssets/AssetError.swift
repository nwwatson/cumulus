/// What the asset pipeline can fail with (ADR 0011).
///
/// Rails analogue: Propshaft's errors — though a duplicate logical path is an
/// error here, where Propshaft lets the first load path win — plus
/// importmap-rails' (which has no boot check: a bad pin there is a 404 in the
/// browser) and tailwindcss-rails' build failures.
public enum AssetError: Error, Equatable, CustomStringConvertible {
    /// Two files in different load paths share one logical path (ADR 0011
    /// decision 2, step 2). `first` and `second` are app-relative paths.
    case duplicateLogicalPath(logicalPath: String, first: String, second: String)

    /// There is no manifest where production expects one.
    case manifestMissing(path: String)

    /// The manifest exists but is not a JSON object of strings.
    case manifestUnreadable(path: String, reason: String)

    /// The importmap has no pin named `application`, the entry module the
    /// rendered tags import (ADR 0011 decision 4).
    case missingApplicationPin

    /// A `pin(_:to:)` names a logical path no load path holds.
    case unresolvedPin(name: String, logicalPath: String)

    /// A `pinAll(from:under:)` directory matched no `.js` asset.
    case unresolvedDirectory(directory: String)

    /// A `pinAll(from:under:)` directory is not under an asset load path.
    case pinAllOutsideLoadPaths(directory: String)

    /// The app has a Tailwind entry stylesheet but no `tailwindcss` binary
    /// was found at `bin/tailwindcss` or on `PATH` (`path`).
    case tailwindNotFound(path: String)

    /// The `tailwindcss` found first (`binary`, its path) reports a `version`
    /// older than 4, which cannot read the generated entry stylesheet.
    case tailwindTooOld(version: String, binary: String)

    /// `tailwindcss` exited with a non-zero status.
    case tailwindFailed(status: Int32)

    /// `gzip` exited with a non-zero status on the asset at `path`.
    case compressionFailed(path: String, status: Int32)

    public var description: String {
        switch self {
        case .duplicateLogicalPath(let logicalPath, let first, let second):
            "two assets have the logical path \"\(logicalPath)\": \(first) and \(second) — rename one"
        case .manifestMissing(let path):
            "no asset manifest at \(path) — run App assets build"
        case .manifestUnreadable(let path, let reason):
            "the asset manifest at \(path) is unreadable (\(reason)) — run App assets build"
        case .missingApplicationPin:
            "the importmap has no pin named \"application\" — add .pin(\"application\") to app/config/importmap.swift"
        case .unresolvedPin(let name, let logicalPath):
            "importmap pin \"\(name)\" → \"\(logicalPath)\" is not an asset in any load path — in production, run App assets build"
        case .unresolvedDirectory(let directory):
            "importmap pinAll \"\(directory)\" matched no .js asset"
        case .pinAllOutsideLoadPaths(let directory):
            "importmap pinAll \"\(directory)\" is not under an asset load path (app/assets/*, app/javascript, vendor/javascript)"
        case .tailwindNotFound(let path):
            "\(Tailwind.entryPath) exists but no tailwindcss binary was found at bin/tailwindcss or on PATH (\(path)) — download the standalone CLI from https://github.com/tailwindlabs/tailwindcss/releases and save it as bin/tailwindcss"
        case .tailwindTooOld(let version, let binary):
            "\(binary) is Tailwind \(version), but \(Tailwind.entryPath) needs Tailwind 4 or later — download the standalone CLI from https://github.com/tailwindlabs/tailwindcss/releases and save it as bin/tailwindcss, which is used before PATH"
        case .tailwindFailed(let status):
            "tailwindcss exited with status \(status)"
        case .compressionFailed(let path, let status):
            "gzip exited with status \(status) on \(path)"
        }
    }
}
