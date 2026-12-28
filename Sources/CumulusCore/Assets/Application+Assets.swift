import CumulusAssets
import CumulusView
import Foundation
import Vapor

extension Application.Cumulus {
    /// The asset pipeline's Vapor side (ADR 0011; its place under
    /// `app.cumulus` is ADR 0097): the `/assets/` middleware, the production
    /// manifest, and the `assets build` command.
    ///
    /// Rails analogue: Propshaft's Rails integration — its server
    /// middleware, `asset_path`'s manifest lookup and
    /// `bin/rails assets:precompile`.
    public var assets: Assets {
        Assets(application: application)
    }

    /// The `app.cumulus.assets` namespace (see ``assets``).
    public struct Assets: Sendable {
        /// The application this namespace configures.
        public let application: Application

        /// Mounts the asset middleware on `/assets/`, loads the manifest
        /// once at boot in production, and registers `App assets build`.
        ///
        /// Rails analogue: what Propshaft's railtie wires up. Call it in
        /// `configure` *before* `FileMiddleware`, so `/assets/` never reaches
        /// it:
        ///
        /// ```swift
        /// app.cumulus.assets.configure()
        /// app.middleware.use(
        ///     FileMiddleware(
        ///         publicDirectory: app.directory.workingDirectory + "public/",
        ///         cachePolicy: .noCache))
        /// ```
        ///
        /// Calling it twice is harmless; the second call does nothing.
        public func configure() {
            guard application.storage[AssetsConfiguredKey.self] != true else { return }
            application.storage[AssetsConfiguredKey.self] = true
            application.middleware.use(AssetMiddleware())
            application.lifecycle.use(AssetBootHandler())
            application.asyncCommands.use(AssetsCommandGroup(), as: "assets")
        }

        /// Validates `importmap`, remembers it for rendering, and then does
        /// everything ``configure()`` does.
        ///
        /// Rails analogue: `config/importmap.rb`, which importmap-rails reads
        /// at boot. Throws ``AssetError/missingApplicationPin`` when no pin is
        /// named `application`, in every environment. The pins' resolution is
        /// checked when a production app boots (the server does not start, and
        /// the error names the pin) and per request in development (a warning
        /// is logged and the rest of the map still renders). A second call
        /// with a different map replaces the first.
        ///
        /// ```swift
        /// try app.cumulus.assets.configure(importmap: importmap)
        /// ```
        public func configure(importmap: Importmap) throws {
            try importmap.validate()
            application.storage[ImportmapKey.self] = importmap
            configure()
        }

        /// The importmap given to ``configure(importmap:)``, if any.
        var importmap: Importmap? {
            application.storage[ImportmapKey.self]
        }

        /// The loaded production manifest, or `nil` outside production (and
        /// before boot, or in an `assets` command run).
        var state: AssetState? {
            get { application.storage[AssetStateKey.self] }
            nonmutating set { application.storage[AssetStateKey.self] = newValue }
        }

        /// How many times `AssetBootHandler.didBoot` has loaded the
        /// production manifest (`AssetState.loads`) — once per production
        /// boot. It does not count every `AssetManifest.read`: a read added
        /// elsewhere (say, per request) would not show up here.
        var manifestLoads: Int {
            state?.loads ?? 0
        }

        /// The `RenderContext` `Rendered.encodeResponse` renders with.
        ///
        /// Production: the manifest's served paths and the importmap tags
        /// resolved once at boot. Otherwise every asset is served under its
        /// logical name, and the importmap (if configured) is rebuilt from a
        /// load-path scan on every call (ADR 0011 decision 3) so a new file
        /// appears without a restart; each unresolved pin is logged as a
        /// warning on `request`. A duplicate logical path throws.
        ///
        /// `flash` is what the page shows (ADR 0029) and `csrfToken` the
        /// form token it writes (ADR 0028 decision 4); only `Rendered` passes
        /// them, so XML and text documents get neither.
        func renderContext(
            for request: Request, flash: FlashMessages = FlashMessages(), csrfToken: String? = nil
        ) throws -> RenderContext {
            if let state {
                return RenderContext(
                    assetPaths: state.paths, importmapTags: state.importmapTags, flash: flash,
                    csrfToken: csrfToken)
            }
            guard let importmap else { return RenderContext(flash: flash, csrfToken: csrfToken) }
            let root = URL(fileURLWithPath: application.directory.workingDirectory)
            let files = try AssetScan.scan(root)
            let resolution = importmap.resolve(
                logicalPaths: files.map(\.logicalPath), servedPath: { "/assets/" + $0 })
            for problem in resolution.problems {
                request.logger.warning("\(problem.description)")
            }
            return RenderContext(
                importmapTags: ImportmapTags.render(resolution), flash: flash, csrfToken: csrfToken)
        }

        /// The `RenderContext` a broadcast renders with (ADR 0071
        /// decision 3): the production manifest's asset paths, or logical
        /// names outside production, and nothing else. No flash, no form
        /// token, and no importmap tags in any environment: a broadcast is a
        /// fragment inside `<template>`, never a page head. It reads
        /// `application.storage` only, so it never throws and never scans
        /// the load path.
        func broadcastRenderContext() -> RenderContext {
            RenderContext(assetPaths: state?.paths ?? [:])
        }
    }
}

/// The production manifest as the middleware and the render context read it.
struct AssetState: Sendable, Equatable {
    /// Logical path → `/assets/<digested name>`.
    var paths: [String: String]

    /// Every digested name relative to `public/assets/` — the only files the
    /// middleware serves in production.
    var servedNames: Set<String>

    /// Those of ``servedNames`` that have a compressed copy (ADR 0115).
    var compressedNames: Set<String>

    /// How many times the manifest has been loaded.
    var loads: Int

    /// The rendered importmap tags, resolved once at boot; empty when the app
    /// has no importmap.
    var importmapTags: SafeHTML
}

private struct AssetStateKey: StorageKey {
    typealias Value = AssetState
}

private struct AssetsConfiguredKey: StorageKey {
    typealias Value = Bool
}

private struct ImportmapKey: StorageKey {
    typealias Value = Importmap
}
