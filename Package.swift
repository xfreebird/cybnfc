// swift-tools-version:5.9
import PackageDescription

// CybNFC core + macOS app + cross-platform CLI.
//
// Platforms:
//  - macOS: CybNFCKit (IOKit HID + CryptoKit), the SwiftUI app `cybnfc`, and `cybnfc-cli`.
//  - Linux: CybNFCKit (hidapi via the CHID system library + swift-crypto) and `cybnfc-cli`.
//    Build the CLI with `swift build --product cybnfc-cli` (the macOS app target is not in that
//    product's graph, so it is skipped). The GTK app lives in its own package under `linux/`.
//  - Windows: a separate .NET solution under `windows/` reimplements the core; it does not use this
//    package.
let package = Package(
    name: "cybnfc",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CybNFCKit", targets: ["CybNFCKit"]),
        .executable(name: "cybnfc", targets: ["CybNFCApp"]),   // SwiftUI app (bundle with make-app.sh)
        .executable(name: "cybnfc-cli", targets: ["CybNFCCLI"]), // headless front end / smoke test
    ],
    dependencies: [
        // swift-crypto provides the same `Crypto` API as CryptoKit off Apple platforms (SHA-256 for
        // the sticker cleanup fingerprint). Linked only on Linux/Windows; macOS uses CryptoKit.
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
    ],
    targets: [
        // hidapi headers for the Linux HID backend (pkg-config: hidapi-hidraw).
        .systemLibrary(
            name: "CHID",
            path: "Sources/CHID",
            pkgConfig: "hidapi-hidraw",
            providers: [
                .apt(["libhidapi-dev"]),
                .yum(["hidapi-devel"]),
            ]
        ),
        .target(
            name: "CybNFCKit",
            dependencies: [
                .target(name: "CHID", condition: .when(platforms: [.linux])),
                .product(name: "Crypto", package: "swift-crypto",
                         condition: .when(platforms: [.linux, .windows])),
            ],
            linkerSettings: [
                .linkedFramework("IOKit", .when(platforms: [.macOS])),
                .linkedFramework("CoreFoundation", .when(platforms: [.macOS])),
            ]
        ),
        .executableTarget(
            name: "CybNFCApp",
            dependencies: ["CybNFCKit"],
            resources: [.process("Resources")],
            linkerSettings: [
                .linkedFramework("SwiftUI", .when(platforms: [.macOS])),
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
            ]
        ),
        .executableTarget(name: "CybNFCCLI", dependencies: ["CybNFCKit"]),
        .testTarget(name: "CybNFCKitTests", dependencies: ["CybNFCKit"]),
        .testTarget(name: "CybNFCAppTests", dependencies: ["CybNFCApp", "CybNFCKit"]),
    ]
)
