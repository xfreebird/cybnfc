// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "cybnfc",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CybNFCKit", targets: ["CybNFCKit"]),
        .executable(name: "cybnfc", targets: ["CybNFCApp"]),   // SwiftUI app (bundle with make-app.sh)
        .executable(name: "cybnfc-cli", targets: ["CybNFCCLI"]), // headless front end / smoke test
    ],
    targets: [
        .target(
            name: "CybNFCKit",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]
        ),
        .executableTarget(
            name: "CybNFCApp",
            dependencies: ["CybNFCKit"],
            resources: [.process("Resources")],
            linkerSettings: [.linkedFramework("SwiftUI"), .linkedFramework("AppKit")]
        ),
        .executableTarget(name: "CybNFCCLI", dependencies: ["CybNFCKit"]),
        .testTarget(name: "CybNFCKitTests", dependencies: ["CybNFCKit"]),
        .testTarget(name: "CybNFCAppTests", dependencies: ["CybNFCApp", "CybNFCKit"]),
    ]
)
