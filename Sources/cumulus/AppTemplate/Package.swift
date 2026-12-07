// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "__APP_NAME__",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(name: "cumulus", path: "__CUMULUS_PATH__"),
        .package(url: "https://github.com/vapor/vapor.git", from: "4.106.0"),
    ],
    targets: [
        // Warnings stay warnings here on purpose: `cumulus dev` keeps the
        // previous server when a build fails, so a warning-as-error mid-edit
        // would freeze what you see, and a toolchain update could break an
        // app that changed nothing. To make the gate enforce it, add
        // `swiftSettings: [.treatAllWarnings(as: .error)]` to the targets
        // below. (A `--path` Cumulus checkout keeps its own setting.)
        .executableTarget(
            name: "App",
            dependencies: [
                .product(name: "Cumulus", package: "cumulus"),
                .product(name: "Vapor", package: "vapor"),
            ],
            path: "app",
            exclude: ["assets", "javascript"],
            plugins: [.plugin(name: "CumulusTemplatePlugin", package: "cumulus")]
        ),
        .testTarget(
            name: "AppTests",
            dependencies: [
                "App",
                .product(name: "CumulusTesting", package: "cumulus"),
                .product(name: "VaporTesting", package: "vapor"),
            ]
        ),
    ]
)
