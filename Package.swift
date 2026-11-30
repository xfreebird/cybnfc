// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "cybnfc",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "cybnfc", targets: ["CybNFCApp"])],
    targets: [
        .target(name: "CybNFCKit", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
        .executableTarget(name: "CybNFCApp", dependencies: ["CybNFCKit"], resources: [.process("Resources")],
                          linkerSettings: [.linkedFramework("SwiftUI"), .linkedFramework("AppKit")]),
        .testTarget(name: "CybNFCKitTests", dependencies: ["CybNFCKit"]),
        .testTarget(name: "CybNFCAppTests", dependencies: ["CybNFCApp", "CybNFCKit"])
    ]
)
