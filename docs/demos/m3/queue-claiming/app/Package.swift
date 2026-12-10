// swift-tools-version:6.2
// The #305 probe's worker: an `App serve` with the probe's jobs registered,
// built only inside `docker build` (see ../probe). It depends on the
// checkout by path, the shape `cumulus new --path` generates, so it sees
// only Cumulus's public API.
import PackageDescription

let package = Package(
    name: "queue-claiming-probe",
    platforms: [.macOS(.v15)],
    dependencies: [
        // `name:` is required: the checkout directory is rarely `cumulus`.
        .package(name: "cumulus", path: "../cumulus"),
        .package(url: "https://github.com/vapor/vapor.git", from: "4.106.0"),
    ],
    targets: [
        .executableTarget(
            name: "App",
            dependencies: [
                .product(name: "Cumulus", package: "cumulus"),
                .product(name: "Vapor", package: "vapor"),
            ]
        )
    ]
)
