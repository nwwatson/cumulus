// swift-tools-version:6.2
import CompilerPluginSupport
import PackageDescription

// Warnings are errors in every target this manifest defines (SE-0480,
// tools 6.2; decided in #62). SwiftPM strips the flag and passes
// -suppress-warnings for *remote* dependencies, but a `.package(path:)`
// consumer (a `cumulus new --path` app, the Prose port) compiles these
// targets with the flag intact — cumulus must build warning-free
// wherever it is built. Plugin targets take no swiftSettings.
// `defaultIsolation` (SE-0466) is deliberately not set: no M0/M1 need.
let strictWarnings: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "cumulus",
    platforms: [.macOS(.v15)],
    products: [
        .library(
            name: "Cumulus",
            targets: [
                "CumulusCore", "CumulusData", "CumulusView",
                "CumulusQueue", "CumulusMail", "CumulusAssets",
            ]
        ),
        .library(name: "CumulusTemplates", targets: ["CumulusTemplates"]),
        .library(name: "CumulusTesting", targets: ["CumulusTesting"]),
        .executable(name: "cumulus", targets: ["cumulus-cli"]),
        .plugin(name: "CumulusTemplatePlugin", targets: ["CumulusTemplatePlugin"]),
    ],
    dependencies: [
        .package(url: "https://github.com/vapor/vapor.git", from: "4.106.0"),
        .package(url: "https://github.com/orlandos-nl/MongoKitten.git", from: "7.2.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        // Exact, so SwiftPM serves its prebuilt swift-syntax for the toolchain
        // instead of compiling it from source (ADR 0013 §1). Known noise: a
        // clean build may print `Internal Error: dataCorrupted(… "Corrupted
        // JSON" …)` from the CumulusDataMacros plugin. It is harmless — the
        // compiler's empty termination message, which swift-syntax handles
        // only from 603.0.0 (swiftlang/swift-syntax#3164) — and no 603+
        // release is prebuilt for our toolchains. Bump only when a 603+
        // prebuilt exists for the deployed toolchain (ADR 0017, #149).
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "602.0.0"),
    ],
    targets: [
        // MARK: Framework
        .target(
            name: "CumulusCore",
            dependencies: ["CumulusView", "CumulusAssets", .product(name: "Vapor", package: "vapor")],
            swiftSettings: strictWarnings
        ),
        .target(
            name: "CumulusData",
            dependencies: [
                "CumulusCore", "CumulusDataMacros",
                .product(name: "MongoKitten", package: "MongoKitten"),
                // MongoKitten's own module for `MongoInvalidUriError`, which
                // it does not re-export; the same package, not a new
                // dependency.
                .product(name: "MongoCore", package: "MongoKitten"),
                // MongoKitten's own module for `MongoGenericErrorReply` and
                // `MongoServerError`, the server errors `db prepare` reads
                // (#106), which MongoKitten re-exports only symbol-by-symbol;
                // the same package, not a new dependency.
                .product(name: "MongoClient", package: "MongoKitten"),
            ],
            swiftSettings: strictWarnings
        ),
        // `@Model` and `@Embedded` (ADR 0013). Host-only; apps reach the
        // macros through CumulusData and never import this module.
        .macro(
            name: "CumulusDataMacros",
            dependencies: [
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
                .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            ],
            swiftSettings: strictWarnings
        ),
        // Depends on nothing, per ADR 0006 and RenderContext's fence: the
        // template runtime must stay reachable without Vapor or CumulusCore.
        .target(name: "CumulusView", swiftSettings: strictWarnings),
        // The template compiler is dependency-free on purpose: it must stay
        // fast to build and usable from both the build plugin and the CLI.
        .target(name: "CumulusTemplates", swiftSettings: strictWarnings),
        // The build plugin's only way to reach the compiler: plugins cannot
        // link package targets. Foundation-only, so every app's clean build
        // pays for nothing beyond CumulusTemplates.
        .executableTarget(
            name: "cumulus-template-compiler", dependencies: ["CumulusTemplates"],
            swiftSettings: strictWarnings
        ),
        // MongoKitten for the claim's `findOneAndUpdate` and the outcome
        // writes (ADR 0040 §4; ADR 0015 permits the import here); Vapor for
        // `Application`, `Request` and the boot handler. Both packages are
        // already in the graph.
        .target(
            name: "CumulusQueue",
            dependencies: [
                "CumulusCore", "CumulusData",
                .product(name: "MongoKitten", package: "MongoKitten"),
                .product(name: "Vapor", package: "vapor"),
            ],
            swiftSettings: strictWarnings
        ),
        // Vapor for `Application`, `Request`, `Client` and `Logger` (the
        // delivery seam, ADR 0042 decision 7); already in the graph.
        .target(
            name: "CumulusMail",
            dependencies: [
                "CumulusCore", "CumulusView", "CumulusQueue", .product(name: "Vapor", package: "vapor"),
            ],
            swiftSettings: strictWarnings
        ),
        // Foundation + CumulusView only (ADR 0011): the digest, load-path scan,
        // manifest and build. The Vapor glue (`app.cumulus.assets`, the middleware,
        // the `assets` command) lives in CumulusCore, which depends on this.
        .target(name: "CumulusAssets", dependencies: ["CumulusView"], swiftSettings: strictWarnings),

        // MARK: Build plugin
        .plugin(
            name: "CumulusTemplatePlugin",
            capability: .buildTool(),
            dependencies: ["cumulus-template-compiler"]
        ),

        // MARK: Fixture app (PRD §3) — the miniature integration app; see
        // Sources/CumulusFixtures/README.md for its inventory and growth rule.
        // Its views/ compile through the plugin on every build, so CI
        // exercises the plugin on both platforms. CumulusQueue for its one
        // job, which broadcasts the fixture's stream (#440, ADR 0071).
        .target(
            name: "CumulusFixtures",
            dependencies: [
                "CumulusCore", "CumulusView", "CumulusData", "CumulusMail", "CumulusQueue", "CumulusTesting",
                .product(name: "Vapor", package: "vapor"),
            ],
            exclude: ["README.md"],
            swiftSettings: strictWarnings,
            plugins: ["CumulusTemplatePlugin"]
        ),

        // MARK: Test support
        // A library for test targets — the repo's own, the fixture's
        // `configure`, and an app's `AppTests` through the `CumulusTesting`
        // product (ADR 0028 decision 2); an app links it in tests only.
        // Vapor's `VaporTesting` is the precedent. It stays free of
        // `Testing` and `VaporTesting` so it is a plain library any target
        // can link: it sends no requests and asserts nothing. `CumulusCore`
        // directly, for `RenderedForm`'s use of the `req.form` decoder;
        // `Vapor` for `TestBrowser`'s `HTTPHeaders` and `ByteBuffer` (ADR
        // 0032 decision 1); the package already depends on both. `CumulusMail`
        // for `Outbox`, the recording delivery (ADR 0042 decision 8).
        // `CumulusQueue` for the queue's test calls, `runRecurring(at:)`,
        // `enqueued(_:)` and `performEnqueued(at:)` (ADR 0040 §9).
        .target(
            name: "CumulusTesting",
            dependencies: [
                "CumulusCore", "CumulusData", "CumulusMail", "CumulusQueue",
                .product(name: "Vapor", package: "vapor"),
            ],
            swiftSettings: strictWarnings
        ),

        // The repo's own child-process runner for test targets (#379): a
        // continuation-based exit wait with output to a temporary file, so a
        // test that runs `swiftc`, `swift build` or a script suspends instead
        // of blocking a cooperative-pool thread. Foundation-only, `package`
        // access, and no product, so no app can import it. Not part of
        // `CumulusTesting`, which apps link; a target because test targets
        // cannot depend on each other. It also holds `onBlockingThread`, for
        // tests whose subject is production code that blocks by design
        // (#379, #382). The repo's `.dockerignore` strips
        // `Tests/` from the build context a generated app's image build
        // uses; that is safe only because no product reaches this target
        // and SwiftPM does not validate unreachable targets. If anything
        // under `Sources/` depends on it, that build fails with
        // `invalid custom path`.
        .target(
            name: "CumulusTestSubprocess", path: "Tests/CumulusTestSubprocess",
            swiftSettings: strictWarnings
        ),

        // MARK: CLI
        .executableTarget(
            name: "cumulus-cli",
            dependencies: [
                // CumulusAssets for `Tailwind.locate` (ADR 0011): Foundation +
                // CumulusView only, so the CLI still links no Vapor.
                "CumulusAssets",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/cumulus",
            resources: [.copy("AppTemplate"), .copy("AuthTemplate")],
            swiftSettings: strictWarnings
        ),

        // MARK: Tests
        .testTarget(
            name: "CumulusCoreTests",
            dependencies: [
                "CumulusCore", "CumulusView", "CumulusAssets", "CumulusTesting", "CumulusTestSubprocess",
                .product(name: "VaporTesting", package: "vapor"),
            ],
            exclude: ["Fixtures"],  // webhook fixtures are read from the source tree via #filePath
            swiftSettings: strictWarnings
        ),
        .testTarget(
            name: "CumulusViewTests",
            // CumulusData because every generated template imports it (ADR
            // 0051), and `CompiledGoldens/` compiles copies of the goldens.
            dependencies: ["CumulusView", "CumulusData"],
            // Sanitizer fixtures are read from the source tree via #filePath,
            // like CumulusTemplatesTests' goldens.
            exclude: ["Sanitizer/Fixtures"],
            swiftSettings: strictWarnings
        ),
        .testTarget(
            name: "CumulusAssetsTests",
            dependencies: ["CumulusAssets", "CumulusTestSubprocess"],
            swiftSettings: strictWarnings
        ),
        .testTarget(
            name: "CumulusTemplatesTests",
            dependencies: ["CumulusTemplates", "CumulusTestSubprocess"],
            // Golden fixtures are read from the source tree via #filePath, not
            // from a resource bundle — update mode has to write them back.
            exclude: ["Goldens", "GoldenHarnessFixtures"],
            swiftSettings: strictWarnings
        ),
        .testTarget(
            name: "CumulusDataTests",
            dependencies: [
                "CumulusData", "CumulusView", "CumulusTesting", "CumulusTestSubprocess",
                .product(name: "VaporTesting", package: "vapor"),
                .product(name: "MongoKitten", package: "MongoKitten"),
            ],
            // Compile-fail fixtures are handed to swiftc by CompileFailTests;
            // compiling them into the target would fail the build on purpose.
            exclude: ["CompileFail"],
            swiftSettings: strictWarnings
        ),
        .testTarget(
            name: "CumulusQueueTests",
            dependencies: [
                "CumulusQueue", "CumulusData", "CumulusCore", "CumulusTesting",
                .product(name: "VaporTesting", package: "vapor"),
                .product(name: "MongoKitten", package: "MongoKitten"),
            ],
            swiftSettings: strictWarnings
        ),
        .testTarget(
            name: "CumulusMailTests",
            dependencies: [
                "CumulusMail", "CumulusCore", "CumulusView", "CumulusTesting", "CumulusQueue", "CumulusData",
                .product(name: "VaporTesting", package: "vapor"),
                .product(name: "MongoKitten", package: "MongoKitten"),
            ],
            swiftSettings: strictWarnings
        ),
        .testTarget(
            name: "CumulusFixturesTests",
            dependencies: [
                "CumulusFixtures", "CumulusView", "CumulusData", "CumulusMail", "CumulusQueue",
                "CumulusTesting",
                .product(name: "VaporTesting", package: "vapor"),
                .product(name: "MongoKitten", package: "MongoKitten"),
            ],
            swiftSettings: strictWarnings
        ),
        .testTarget(
            name: "CumulusTemplateCompilerTests",
            dependencies: ["cumulus-template-compiler", "CumulusTemplates"],
            swiftSettings: strictWarnings
        ),
        .testTarget(
            name: "CumulusCLITests",
            // `Logging` is reached through `CumulusTesting` on purpose:
            // swift-log is not a declared package of this manifest.
            // CumulusCore and CumulusTemplates (targets of this package)
            // pin the CLI's copies of the plural, underscore and view-type
            // naming rules against the framework's (ADR 0033). CumulusQueue
            // for `WorkerTimings`: the dev loop's and the compose file's stop
            // timeouts are pinned against the queue's shutdown grace (#304).
            // Vapor for `HTTPServer.Configuration`'s default `shutdownTimeout`,
            // the other half of the stop budget (#345).
            dependencies: [
                "cumulus-cli", "CumulusCore", "CumulusData", "CumulusQueue", "CumulusTemplates",
                "CumulusTesting", "CumulusTestSubprocess",
                .product(name: "MongoKitten", package: "MongoKitten"),
                .product(name: "Vapor", package: "vapor"),
            ],
            // Generator goldens are read from the source tree via #filePath;
            // their `.swift` files must not compile into the test target.
            exclude: ["Goldens"],
            swiftSettings: strictWarnings
        ),
    ]
)

// Macro-expansion tests are macOS-only. A test target that depends directly
// on a `.macro` target moves Linux's single test product to the host
// ("tool") destination (`cumulusPackageTests-tool.build`), and that
// destination emits no `cumulus_cli.swiftmodule`, so `CumulusCLITests`'
// `@testable import cumulus_cli` fails with `no such module 'cumulus_cli'`;
// macOS is unaffected. The expansion pins are platform-independent text, and
// Linux still exercises the compiled expansion through `CumulusDataTests` and
// the fixture. Swift Testing only: SwiftSyntaxMacrosTestSupport reports
// through XCTest, so the generic support is bridged in MacroTesting.swift.
#if !os(Linux)
    package.targets.append(
        .testTarget(
            name: "CumulusDataMacrosTests",
            dependencies: [
                "CumulusDataMacros",
                .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
            ],
            swiftSettings: strictWarnings
        )
    )
#endif
