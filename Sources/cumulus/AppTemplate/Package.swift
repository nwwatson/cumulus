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
        .executableTarget(
            name: "App",
            dependencies: [
                .product(name: "Cumulus", package: "cumulus"),
                .product(name: "Vapor", package: "vapor"),
            ],
            path: "app",
            exclude: ["assets"],
            plugins: [.plugin(name: "CumulusTemplatePlugin", package: "cumulus")]
        ),
        .testTarget(
            name: "AppTests",
            dependencies: [
                "App",
                .product(name: "VaporTesting", package: "vapor"),
            ]
        ),
    ]
)
