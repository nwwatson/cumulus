import CumulusView
import Vapor

extension Application {
    /// The asset pipeline's Vapor side (ADR 0011): the `/assets/` middleware,
    /// the production manifest, and the `assets build` command.
    ///
    /// Rails analogue: Propshaft's Rails integration — its server
    /// middleware, `asset_path`'s manifest lookup and
    /// `bin/rails assets:precompile`.
    public var assets: Assets {
        Assets(application: self)
    }

    /// The `app.assets` namespace (see ``Application/assets``).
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
        /// app.assets.configure()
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

        /// The `RenderContext` `Rendered.encodeResponse` renders with: the
        /// manifest's served paths in production, empty otherwise (every
        /// asset served under its logical name).
        var renderContext: RenderContext {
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

    /// How many times the manifest has been loaded.
    var loads: Int
}

private struct AssetStateKey: StorageKey {
    typealias Value = AssetState
}

private struct AssetsConfiguredKey: StorageKey {
    typealias Value = Bool
}
