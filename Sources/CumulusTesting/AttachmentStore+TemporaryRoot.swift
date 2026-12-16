import CumulusCore
import Foundation
import Vapor

extension AttachmentStore {
    /// Configures storage at a fresh directory under the system temp
    /// directory, removed when the application shuts down, and returns the
    /// root (ADR 0069 decision 11, ADR 0082 decision 10). A test stores,
    /// serves and downloads files as the app does, and no test writes
    /// `storage/` into the working directory.
    ///
    /// Rails analogue: `config.active_storage.service = :test`, a Disk
    /// service rooted in `tmp/storage`. It diverges on purpose: each
    /// application gets its own root, so parallel tests never share files.
    ///
    /// ```swift
    /// try app.cumulus.attachments.configureTemporaryRoot()
    /// ```
    @discardableResult
    public func configureTemporaryRoot() throws -> String {
        let root = try Self.makeTemporaryRoot(for: application)
        try configure(root: root)
        return root
    }

    /// As ``configureTemporaryRoot()``, registering `variants`.
    @discardableResult
    public func configureTemporaryRoot<V: AttachmentVariant>(variants: V.Type) throws -> String {
        let root = try Self.makeTemporaryRoot(for: application)
        try configure(root: root, variants: variants)
        return root
    }

    private static func makeTemporaryRoot(for application: Application) throws -> String {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-attachments-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        application.lifecycle.use(TemporaryRootRemover(root: root))
        return root.path + "/"
    }
}

/// Removes a temporary attachment root when the application shuts down.
private struct TemporaryRootRemover: LifecycleHandler {
    let root: URL

    func shutdown(_ application: Application) {
        try? FileManager.default.removeItem(at: root)
    }
}
