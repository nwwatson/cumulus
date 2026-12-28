// swift-tools-version:6.2
import PackageDescription

// The Cumulus guides: a static site generator and the samples the guides
// show (M6, #560). A package of its own, so swift-markdown never enters the
// framework's dependency graph, and the samples see only the public API, the
// way an app does.
let strictWarnings: [SwiftSetting] = [.treatAllWarnings(as: .error)]

/// One module per guide, so two guides can both declare a `Post`. The files
/// come from the guides' code blocks. `bin/guides` writes them, then names the
/// modules in CUMULUS_GUIDES. Without it the package is the generator alone.
func samples(_ name: String) -> Target {
    .target(
        name: "\(name)Samples",
        dependencies: [
            .product(name: "Cumulus", package: "cumulus"),
            // An app links it in its tests only; here a guide's tests are in the same module.
            .product(name: "CumulusTesting", package: "cumulus"),
            .product(name: "Vapor", package: "vapor"),
            .product(name: "VaporTesting", package: "vapor"),
        ],
        path: "Samples/\(name)",
        swiftSettings: strictWarnings,
        plugins: [.plugin(name: "CumulusTemplatePlugin", package: "cumulus")]
    )
}

let guides = (Context.environment["CUMULUS_GUIDES"] ?? "").split(separator: ",").map(String.init)

let package = Package(
    name: "cumulus-guides",
    platforms: [.macOS(.v15)],
    dependencies: [
        // `name:` is required: the checkout directory is rarely `cumulus`.
        .package(name: "cumulus", path: ".."),
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.9.0"),
        // The version the framework pins (ADR 0017).
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "602.0.0"),
    ]
        // Only the samples use it.
        + (guides.isEmpty ? [] : [.package(url: "https://github.com/vapor/vapor.git", from: "4.106.0")]),
    targets: [
        .target(
            name: "GuidesSite",
            dependencies: [
                .product(name: "Cumulus", package: "cumulus"),
                .product(name: "CumulusTemplates", package: "cumulus"),
                .product(name: "Markdown", package: "swift-markdown"),
                .product(name: "SwiftIDEUtils", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ],
            swiftSettings: strictWarnings,
            plugins: [.plugin(name: "CumulusTemplatePlugin", package: "cumulus")]
        ),
        .executableTarget(name: "guides", dependencies: ["GuidesSite"], swiftSettings: strictWarnings),
        .testTarget(name: "GuidesSiteTests", dependencies: ["GuidesSite"], swiftSettings: strictWarnings),
    ] + guides.map(samples)
)
