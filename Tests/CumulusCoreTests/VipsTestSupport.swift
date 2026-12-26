import CumulusTestSubprocess
import Foundation
import Testing

@testable import CumulusCore

/// The real `vips`, for the tests that build variants with it (#438, ADR
/// 0069 decision 11): they carry
/// `.enabled("vips not found on PATH (brew install vips)") { await TestVips.isAvailable() }`
/// and skip cleanly without it, as Mongo tests do without mongod.
enum TestVips {
    /// `vips --version` run once per test process.
    private static let availability = Task<Bool, Never> {
        guard let result = try? await TestSubprocess.run(["vips", "--version"]) else { return false }
        return result.status == 0
    }

    /// Whether `vips --version` runs from this process's `PATH`.
    static func isAvailable() async -> Bool {
        await availability.value
    }

    /// A tool failed while making a fixture.
    struct ToolFailed: Error, CustomStringConvertible {
        var arguments: [String]
        var output: String
        var description: String { "\(arguments.joined(separator: " ")) failed: \(output)" }
    }

    /// Runs `vips` (or `vipsheader`, given first) with `arguments` in
    /// `directory`; throws unless it exits 0. Returns its output.
    @discardableResult
    static func run(_ arguments: [String], in directory: String) async throws -> String {
        let result = try await TestSubprocess.run(arguments, in: URL(fileURLWithPath: directory))
        guard result.status == 0 else { throw ToolFailed(arguments: arguments, output: result.output) }
        return result.output
    }

    /// Makes a `width` × `height` image at `directory/name`, its type from
    /// the extension: three bands of black, or four (half-opaque) with
    /// `alpha`. Returns the file's bytes.
    static func image(
        _ name: String, width: Int, height: Int, alpha: Bool = false, in directory: String
    ) async throws -> Data {
        let base = "\(name).base.v"
        try await run(["vips", "black", base, "\(width)", "\(height)", "--bands", "3"], in: directory)
        var source = base
        if alpha {
            source = "\(name).alpha.v"
            try await run(["vips", "bandjoin_const", base, source, "128"], in: directory)
        }
        try await run(["vips", "copy", source, name], in: directory)
        return try Data(contentsOf: URL(fileURLWithPath: directory + "/" + name))
    }

    /// A `width` × `height` greyscale JPEG of Gaussian noise: unlike black,
    /// most of its bytes are scan data, so cutting it in half truncates the
    /// scan and not the headers.
    static func noisyJPEG(_ name: String, width: Int, height: Int, in directory: String) async throws -> Data
    {
        try await run(["vips", "gaussnoise", "\(name).noise.v", "\(width)", "\(height)"], in: directory)
        try await run(["vips", "cast", "\(name).noise.v", "\(name).cast.v", "uchar"], in: directory)
        try await run(["vips", "copy", "\(name).cast.v", name], in: directory)
        return try Data(contentsOf: URL(fileURLWithPath: directory + "/" + name))
    }
}

/// A fake `vips`: a `/bin/sh` script written into a test's own directory,
/// which records what it was asked to do there (#438). The builder runs
/// `vips thumbnail <in> <out>[options] <w> …`, so the script's `$2` is the
/// input and `$3`, less its bracket suffix, the output. `--version` exits 0
/// unless the mode says otherwise.
///
/// What it leaves in its directory: `count` (one line per `thumbnail`),
/// `pid` (`hang`), `pids` (`hangOn`, `hold`), `env.last` (every run: the environment it was given),
/// `peaks` (`copy`: how many copies of the script were running when each
/// started).
struct FakeVips {
    enum Mode: Sendable, CustomStringConvertible {
        /// Counts, sleeps `milliseconds`, copies the input to the output with
        /// mode 0644, as vips writes under a 022 umask.
        case copy(milliseconds: Int = 0)
        /// Writes its pid, then `exec sleep 600`: the pid the builder kills.
        case hang
        /// For an output named `<key>.<spec>.…` with `spec` one of `specs`:
        /// appends its pid to `pids` and `exec sleep 600`. Copies for the
        /// rest (#535).
        case hangOn(specs: [String])
        /// Copies the input aside, appends its pid to `pids` (the input is
        /// held, as real vips has it open), waits for ``FakeVips/release()``
        /// (at most 600 s), then writes the held copy to the output with mode
        /// 0644 and exits 0 (#536).
        case hold
        /// Writes half a file to the output, prints to stderr, exits 1.
        case fail
        /// Kills itself with `SIGKILL`.
        case die
        /// Exits 0 with a zero-byte output.
        case empty
        /// Copies; for reading `env.last`.
        case env
        /// `--version` exits 1.
        case versionFails
        /// `--version` sleeps 600 s.
        case versionHangs
        /// `--version` removes `path`, then exits 1: a purge landing inside
        /// the development fallback's availability check (#558).
        case versionFailsRemoving(path: String)
        /// Exits 0 with the output a relative symlink to a full copy beside
        /// it: the builder's checks find a regular file in `tmp/variants/`,
        /// and once renamed into the key's directory it names nothing, so
        /// the build succeeds and its variant cannot be opened (#558).
        case danglingOutput

        var description: String {
            switch self {
            case .copy: "copy"
            case .hang: "hang"
            case .hangOn: "hangOn"
            case .hold: "hold"
            case .fail: "fail"
            case .die: "die"
            case .empty: "empty"
            case .env: "env"
            case .versionFails: "versionFails"
            case .versionHangs: "versionHangs"
            case .versionFailsRemoving: "versionFailsRemoving"
            case .danglingOutput: "danglingOutput"
            }
        }
    }

    /// The directory the script and its records live in.
    let directory: String

    /// The script's path.
    var path: String { directory + "/vips" }

    /// A fresh directory under the system temp directory; remove it with
    /// ``remove()``.
    init() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "cumulus-fake-vips-\(UUID().uuidString)", isDirectory: true
        ).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directory = url.path
    }

    /// Writes (or replaces) the script for `mode`, mode `0755`, through
    /// `TestScript` so this process never holds a write descriptor on a script
    /// it is about to run (ETXTBSY on Linux, #531).
    func write(_ mode: Mode) async throws {
        let version: String
        switch mode {
        case .versionFails: version = "exit 1"
        case .versionHangs: version = "exec /bin/sleep 600"
        case .versionFailsRemoving(let path): version = "/bin/rm -f \"\(path)\"; exit 1"
        default: version = "exit 0"
        }
        let action: String
        // Runs first, before the env dump forks anything: `hangOn` records its
        // pid here so a builder that kills the child early still leaves it.
        var prologue = ""
        switch mode {
        case .copy(let milliseconds):
            let seconds = String(format: "%.3f", Double(milliseconds) / 1000)
            action = """
                touch "$D/running.$$"
                ls "$D" | grep -c '^running\\.' >> "$D/peaks"
                sleep \(seconds)
                cat "$2" > "$out" && chmod 644 "$out"
                rm -f "$D/running.$$"
                """
        case .hang:
            // Not for `--version`, which the middleware runs first in
            // `.testing`: that child exits at once, so its pid would satisfy
            // a wait for the hung build's and then be "gone" vacuously.
            prologue = """
                [ "$1" = "--version" ] || echo $$ > "\(directory)/pid"
                """
            action = """
                exec /bin/sleep 600
                """
        case .hangOn(let specs):
            // Scratch outputs are `tmp/variants/<key>.<spec>.<token>.<ext>` (#536).
            let names = specs.map { "*.\($0).*" }.joined(separator: "|")
            let anywhere = specs.map { "*/*.\($0).*" }.joined(separator: "|")
            prologue = """
                D="\(directory)"
                case "${3%%\\[*}" in
                \(anywhere))
                    echo $$ >> "$D/pids"
                    ;;
                esac
                """
            action = """
                case "${out##*/}" in
                \(names))
                    exec /bin/sleep 600
                    ;;
                esac
                cat "$2" > "$out" && chmod 644 "$out"
                """
        case .hold:
            action = """
                cat "$2" > "$D/held.$$" || exit 1
                echo $$ >> "$D/pids"
                i=0
                while [ ! -e "$D/release" ] && [ $i -lt 12000 ]; do
                    /bin/sleep 0.05
                    i=$((i + 1))
                done
                cat "$D/held.$$" > "$out" && chmod 644 "$out"
                rm -f "$D/held.$$"
                """
        case .fail:
            action = """
                head -c 10 "$2" > "$out"
                echo "fake vips: this failure is on purpose" >&2
                exit 1
                """
        case .die:
            action = "kill -9 $$"
        case .empty:
            action = ": > \"$out\""
        case .danglingOutput:
            action = """
                cat "$2" > "$out.target" && ln -s "${out##*/}.target" "$out"
                """
        case .env:
            action = """
                cat "$2" > "$out" && chmod 644 "$out"
                """
        case .versionFails, .versionHangs, .versionFailsRemoving:
            action = "cat \"$2\" > \"$out\" && chmod 644 \"$out\""
        }
        let script = """
            #!/bin/sh
            # fake vips (#438), mode \(mode)
            \(prologue)
            /usr/bin/env > "\(directory)/env.last"
            PATH=/usr/bin:/bin
            D="\(directory)"
            if [ "$1" = "--version" ]; then \(version); fi
            echo "$*" >> "$D/count"
            out="${3%%\\[*}"
            \(action)
            """
        try await TestScript.write(script, to: URL(fileURLWithPath: path))
    }

    /// The lines of the record file `name`, or `[]` when it does not exist.
    func lines(_ name: String) -> [String] {
        guard let text = try? String(contentsOfFile: directory + "/" + name, encoding: .utf8) else {
            return []
        }
        return text.split(separator: "\n").map(String.init)
    }

    /// Lets every `hold` child go on and write its output.
    func release() {
        _ = FileManager.default.createFile(atPath: directory + "/release", contents: Data())
    }

    /// Whether the record file `name` exists.
    func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: directory + "/" + name)
    }

    func remove() {
        try? FileManager.default.removeItem(atPath: directory)
    }
}

extension AttachmentStore {
    /// Points the variant builder at `fake` with `timeout`, `concurrency` and
    /// the slot wait and timeout memory settings, after `configure`.
    ///
    /// `--version` gets 30 s, not production's 5: when the fake starts too
    /// slowly on a loaded host, `isAvailable()` remembers "no vips" for the
    /// app's life, and every request then serves the original with a 200 and
    /// never runs the fake (#604, as #557 at boot).
    func useFakeVips(
        _ fake: FakeVips, timeout: Duration = .seconds(30), concurrency: Int = 2,
        slotWait: Duration = .seconds(10), retryAfterTimeout: Duration = .seconds(600),
        rememberedTimeouts: Int = 64
    ) throws {
        try useVariantBuilder(
            VariantBuilderSettings(
                executable: .path(fake.path), timeout: timeout, concurrency: concurrency,
                versionTimeout: .seconds(30), slotWait: slotWait, retryAfterTimeout: retryAfterTimeout,
                rememberedTimeouts: rememberedTimeouts))
    }
}

/// Polls `condition` every 20 ms until it holds, recording an issue and
/// returning `false` when `within` passes first. The limit is a generous
/// ceiling for a loaded host, not a bound under test (#582).
func waitFor(
    within limit: Duration = .seconds(60), _ comment: Comment,
    sourceLocation: SourceLocation = #_sourceLocation, _ condition: () async throws -> Bool
) async throws -> Bool {
    let deadline = ContinuousClock.now.advanced(by: limit)
    while ContinuousClock.now < deadline {
        if try await condition() { return true }
        try await Task.sleep(for: .milliseconds(20))
    }
    if try await condition() { return true }
    Issue.record("timed out after \(limit): \(comment)", sourceLocation: sourceLocation)
    return false
}

/// The files in the key directory of `key` under `root`, sorted.
func keyDirectoryContents(_ root: String, _ key: AttachmentKey) throws -> [String] {
    let directory = DiskLayout(root: root).publicDirectory(for: key)
    return try FileManager.default.contentsOfDirectory(atPath: directory).sorted()
}

/// The files in `tmp/variants/` under `root`, sorted; `[]` when the
/// directory does not exist.
func scratchContents(_ root: String) -> [String] {
    let directory = DiskLayout(root: root).variantScratchDirectory
    return ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).sorted()
}
