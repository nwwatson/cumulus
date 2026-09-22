// swift-tools-version:6.2
import PackageDescription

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
        .executable(name: "cumulus", targets: ["cumulus-cli"]),
        .plugin(name: "CumulusTemplatePlugin", targets: ["CumulusTemplatePlugin"]),
    ],
    dependencies: [
        .package(url: "https://github.com/vapor/vapor.git", from: "4.106.0"),
        .package(url: "https://github.com/orlandos-nl/MongoKitten.git", from: "7.2.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
    ],
    targets: [
        // MARK: Framework
        .target(
            name: "CumulusCore",
            dependencies: ["CumulusView", .product(name: "Vapor", package: "vapor")]
        ),
        .target(
            name: "CumulusData",
            dependencies: [
                "CumulusCore",
                .product(name: "MongoKitten", package: "MongoKitten"),
            ]
        ),
        // Depends on nothing, per ADR 0006 and RenderContext's fence: the
        // template runtime must stay reachable without Vapor or CumulusCore.
        .target(name: "CumulusView"),
        // The template compiler is dependency-free on purpose: it must stay
        // fast to build and usable from both the build plugin and the CLI.
        .target(name: "CumulusTemplates"),
        // The build plugin's only way to reach the compiler: plugins cannot
        // link package targets. Foundation-only, so every app's clean build
        // pays for nothing beyond CumulusTemplates.
        .executableTarget(name: "cumulus-template-compiler", dependencies: ["CumulusTemplates"]),
        .target(name: "CumulusQueue", dependencies: ["CumulusCore", "CumulusData"]),
        .target(name: "CumulusMail", dependencies: ["CumulusCore", "CumulusView"]),
        .target(name: "CumulusAssets", dependencies: ["CumulusCore"]),

        // MARK: Build plugin
        .plugin(
            name: "CumulusTemplatePlugin",
            capability: .buildTool(),
            dependencies: ["cumulus-template-compiler"]
        ),

        // MARK: Fixture app (PRD §3) — the miniature integration app; see
        // Sources/CumulusFixtures/README.md for its inventory and growth rule.
        // Its views/ compile through the plugin on every build, so CI
        // exercises the plugin on both platforms.
        .target(
            name: "CumulusFixtures",
            dependencies: [
                "CumulusCore", "CumulusView", "CumulusData",
                .product(name: "Vapor", package: "vapor"),
            ],
            exclude: ["README.md"],
            plugins: ["CumulusTemplatePlugin"]
        ),

        // MARK: CLI
        .executableTarget(
            name: "cumulus-cli",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ],
            path: "Sources/cumulus",
            resources: [.copy("AppTemplate")]
        ),

        // MARK: Tests
        .testTarget(
            name: "CumulusCoreTests",
            dependencies: [
                "CumulusCore", "CumulusView",
                .product(name: "VaporTesting", package: "vapor"),
            ]
        ),
        .testTarget(name: "CumulusViewTests", dependencies: ["CumulusView"]),
        .testTarget(
            name: "CumulusTemplatesTests",
            dependencies: ["CumulusTemplates"],
            // Golden fixtures are read from the source tree via #filePath, not
            // from a resource bundle — update mode has to write them back.
            exclude: ["Goldens", "GoldenHarnessFixtures"]
        ),
        .testTarget(name: "CumulusDataTests", dependencies: ["CumulusData"]),
        .testTarget(
            name: "CumulusFixturesTests",
            dependencies: [
                "CumulusFixtures", "CumulusView", "CumulusData",
                .product(name: "VaporTesting", package: "vapor"),
                .product(name: "MongoKitten", package: "MongoKitten"),
            ]
        ),
        .testTarget(
            name: "CumulusTemplateCompilerTests",
            dependencies: ["cumulus-template-compiler", "CumulusTemplates"]
        ),
        .testTarget(name: "CumulusCLITests", dependencies: ["cumulus-cli"]),
    ]
)
