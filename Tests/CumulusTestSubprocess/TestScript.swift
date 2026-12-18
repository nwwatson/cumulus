import Foundation

/// Writes a script a test is about to run (#531).
///
/// Rule: a test that runs a script writes it with this helper.
///
/// On Linux `execve` fails with `ETXTBSY` while any process holds the inode
/// open for writing. The suite runs in one process and many tests spawn
/// children. When one test has a script's write descriptor open and another
/// thread spawns a child at that moment, the child holds a copy of the
/// descriptor until it closes it or execs; if the first test runs its script
/// inside that window, the exec fails with "Text file busy".
///
/// `O_CLOEXEC` does not close the window: a child cloned while the descriptor
/// is open holds it until its close action runs. A probe in `swift:6.2-noble`
/// with eight threads spawning `/bin/true` gave about 142 failures in 30000
/// runs with `O_CLOEXEC`, and none in 5000 runs with the approach below.
/// Writing to a temporary name and renaming in-process does not help either,
/// since it is the same inode. A retry would have to live in the production
/// spawn paths (`ChildProcess`, `ChildCommand`, `Tailwind`), which a test-only
/// fault does not justify.
///
/// So the bytes are written by a short-lived `/bin/sh` child: this process
/// never holds a write descriptor on the inode, and no test thread can fork
/// from the child. When `write` returns the inode has no writers and never
/// gets one.
///
/// Input limits: `contents` travels as one argument, so a NUL character in it
/// truncates the script, and Linux refuses a single argument over about 128 KB.
package enum TestScript {
    /// Thrown when the writing child exits non-zero.
    package struct WriteFailed: Error, CustomStringConvertible {
        package let path: String
        package let status: Int32
        package let output: String

        package var description: String {
            "writing script \(path) failed with status \(status): \(output)"
        }
    }

    /// Writes `contents` to `url` as an executable (mode 0755), replacing any
    /// file there, without this process ever opening it for writing. The
    /// parent directory must exist. A replacement is a new inode.
    package static func write(_ contents: String, to url: URL) async throws {
        let result = try await TestSubprocess.run([
            "/bin/sh", "-c",
            #"printf '%s' "$1" > "$2.tmp.$$" && /bin/chmod 755 "$2.tmp.$$" && /bin/mv -f "$2.tmp.$$" "$2""#,
            "sh", contents, url.path,
        ])
        guard result.status == 0 else {
            throw WriteFailed(path: url.path, status: result.status, output: result.output)
        }
    }

    /// Replaces the file at `url` with a copy of itself made by `write`: for a
    /// script this process wrote by other means (a generator).
    package static func rewrite(_ url: URL) async throws {
        try await write(String(contentsOf: url, encoding: .utf8), to: url)
    }
}
