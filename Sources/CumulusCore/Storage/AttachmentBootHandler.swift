import Foundation
import Vapor

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// Storage's boot checks (ADR 0069 decision 4, ADR 0082 decision 11, the
/// ADR 0042 decision 4 pattern), installed once by
/// `app.cumulus.attachments.configure(root:)` or by `routes(_:)` for a table
/// with an upload route, whichever runs first.
///
/// Outside development and testing, and not for `App assets build` (the
/// image's build stage has no volume, as `AssetBootHandler` exempts it):
///
/// - with storage configured, the root's `public/`, `private/` and
///   `tmp/uploads/` are made and a probe file is written and removed in
///   `tmp/uploads/`, or boot throws
///   ``AttachmentError/rootNotWritable(root:reason:)``. A write, not
///   `access(2)`, which answers yes for root on a read-only mount;
/// - with storage configured and a variant set registered, `vips --version`
///   is run (found on `PATH`, at most 5 s, the thread blocked meanwhile:
///   milliseconds in practice), or boot throws
///   ``AttachmentError/vipsUnavailable(reason:environment:)`` (ADR 0069
///   decision 6, ADR 0084 decisions G1 and G9). `assets` is exempt: the
///   image's build stage has no vips by design;
/// - with an upload route and no storage, boot throws
///   ``AttachmentError/uploadRouteWithoutStorage(method:path:environment:)``.
///
/// In every environment, when the command is `serve` (or none), the spool
/// `tmp/uploads/` and the variant scratch directory `tmp/variants/` lose
/// what a crash left there: every file not written to for an hour (ADR 0082
/// decision 11 and ADR 0084 decision G7, amended 2026-12-28). A younger file
/// may belong to another server on the same root, such as the old container
/// of a deploy, so it stays until a later start.
///
/// Only the sync `didBoot` is implemented: the async default forwards to it,
/// and `VaporTesting`'s `app.testing()` calls only the sync path.
package struct AttachmentBootHandler: LifecycleHandler {
    package func didBoot(_ application: Application) throws {
        let environment = application.environment
        let configuration = application.cumulus.attachments.configuration
        if environment != .development, environment != .testing,
            !AssetBootHandler.isAssetsCommand(environment.arguments)
        {
            if let configuration {
                try Self.checkWritable(configuration.layout)
                if !configuration.transforms.isEmpty {
                    try Self.checkVips(configuration.builder, environment: environment.name)
                }
            } else if let route = application.storage[FirstUploadRouteKey.self] {
                throw AttachmentError.uploadRouteWithoutStorage(
                    method: route.method, path: route.path, environment: environment.name)
            }
        }
        if let configuration, Self.isServeCommand(environment.arguments) {
            Self.sweep(configuration.layout.spoolDirectory, logger: application.logger)
            Self.sweep(configuration.layout.variantScratchDirectory, logger: application.logger)
        }
    }

    /// How long a file in `tmp/` must have gone without a write before the
    /// boot sweep takes it for a leftover. An upload in flight is written to
    /// all the time and a build ends within its 30 s timeout, so an hour
    /// leaves room for a slow action and for servers whose clocks differ.
    static let leftoverAge: TimeInterval = 60 * 60

    /// Installs the handler once per application.
    static func installOnce(on application: Application) {
        guard application.storage[AttachmentBootHandlerInstalledKey.self] != true else { return }
        application.storage[AttachmentBootHandlerInstalledKey.self] = true
        application.lifecycle.use(AttachmentBootHandler())
    }

    /// Remembers the first upload route `routes(_:)` registered (a hidden
    /// `_method` POST included) and installs the handler, so an app that
    /// never configures storage is refused at boot outside development and
    /// testing. Checking at boot makes the order of the two calls in
    /// `configure` irrelevant.
    static func recordUploadRoute(method: String, path: String, on application: Application) {
        if application.storage[FirstUploadRouteKey.self] == nil {
            application.storage[FirstUploadRouteKey.self] = UploadRouteRecord(method: method, path: path)
        }
        installOnce(on: application)
    }

    /// Whether `arguments` (executable first) run `serve`, or no command at
    /// all, which Vapor runs as `serve`.
    package static func isServeCommand(_ arguments: [String]) -> Bool {
        guard let command = arguments.dropFirst().first else { return true }
        return command == "serve" || command.hasPrefix("-")
    }

    /// Makes the root's three directories and writes and removes a probe
    /// file in the spool.
    static func checkWritable(_ layout: DiskLayout) throws {
        do {
            for directory in [layout.publicDirectory, layout.privateDirectory, layout.spoolDirectory] {
                try AttachmentStore.makeDirectories(directory)
            }
        } catch AttachmentError.writeFailed(let path, let reason) {
            throw AttachmentError.rootNotWritable(root: layout.root, reason: "\(path): \(reason)")
        }
        let probe = layout.spoolDirectory + "boot-probe-" + AttachmentKey.random().description
        let descriptor = open(probe, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw AttachmentError.rootNotWritable(
                root: layout.root, reason: "\(probe): \(String(cString: strerror(errno)))")
        }
        let written = [UInt8(ascii: "x")].withUnsafeBytes { pwrite(descriptor, $0.baseAddress!, 1, 0) }
        let failure = written == 1 ? nil : String(cString: strerror(errno))
        close(descriptor)
        unlink(probe)
        if let failure {
            throw AttachmentError.rootNotWritable(root: layout.root, reason: "\(probe): \(failure)")
        }
    }

    /// Runs `vips --version` as `builder` would find it, or throws
    /// ``AttachmentError/vipsUnavailable(reason:environment:)``.
    static func checkVips(_ builder: VariantBuilder, environment: String) throws {
        let settings = builder.settings
        guard let executable = settings.resolveExecutable() else {
            throw AttachmentError.vipsUnavailable(
                reason: "no executable named vips was found on PATH", environment: environment)
        }
        let outcome = ChildCommand.runBlocking(
            executable, arguments: ["--version"],
            environment: VipsCommand.environment(temporaryDirectory: builder.layout.temporaryDirectory),
            timeout: settings.versionTimeout)
        let reason: String
        switch outcome {
        case .exited(status: 0):
            return
        case .exited(let status):
            reason = "\(executable) --version exited with status \(status)"
        case .signalled(let signal):
            reason = "\(executable) --version was ended by signal \(signal)"
        case .timedOut:
            reason = "\(executable) --version did not answer within \(settings.versionTimeout)"
        case .spawnFailed(let failure):
            reason = failure
        }
        throw AttachmentError.vipsUnavailable(reason: reason, environment: environment)
    }

    /// Removes the files in `directory`, one of the root's `tmp/`
    /// directories, that nothing has written to for ``leftoverAge``; a
    /// missing directory is nothing to do, and so is a file that goes away
    /// meanwhile, because another server may be at work here.
    static func sweep(_ directory: String, logger: Logger) {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: directory) else { return }
        let cutoff = Date().addingTimeInterval(-leftoverAge)
        for name in names {
            let path = directory + name
            guard let written = try? files.attributesOfItem(atPath: path)[.modificationDate] as? Date,
                written < cutoff
            else { continue }
            do {
                try files.removeItem(atPath: path)
            } catch CocoaError.fileNoSuchFile {
                continue
            } catch {
                logger.warning("A file left by a crash could not be removed: \(path) (\(error))")
            }
        }
    }
}

/// An upload route's method and display path.
struct UploadRouteRecord: Sendable {
    var method: String
    var path: String
}

private struct FirstUploadRouteKey: StorageKey {
    typealias Value = UploadRouteRecord
}

private struct AttachmentBootHandlerInstalledKey: StorageKey {
    typealias Value = Bool
}
