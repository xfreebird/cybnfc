// swift-tools-version:5.9
// CybNFC for GNOME — GTK4 + libadwaita through their C API (no wrapper packages), on the shared
// CybNFCKit core from the root package. See README.md for the build dependencies.
//
//   Fedora:  sudo dnf install gtk4-devel libadwaita-devel hidapi-devel swift
//   Debian:  sudo apt install libgtk-4-dev libadwaita-1-dev libhidapi-dev
//
// Build & run:  swift run cybnfc-gnome
import PackageDescription

let package = Package(
    name: "CybNFCGnome",
    platforms: [.macOS(.v14)],   // CybNFCKit's floor; ignored on Linux
    products: [
        .executable(name: "cybnfc-gnome", targets: ["CybNFCGnome"]),
    ],
    dependencies: [
        .package(path: ".."),
    ],
    targets: [
        // GTK 4 + libadwaita 1.x headers (pkg-config pulls in gtk4, gio, glib, pango, cairo...).
        .systemLibrary(
            name: "CAdwaita",
            path: "Sources/CAdwaita",
            pkgConfig: "libadwaita-1",
            providers: [
                .apt(["libadwaita-1-dev"]),
                .yum(["libadwaita-devel"]),
                .brew(["libadwaita"]),
            ]
        ),
        .executableTarget(
            name: "CybNFCGnome",
            dependencies: [
                "CAdwaita",
                .product(name: "CybNFCKit", package: "cybnfc"),
            ],
            path: "Sources/CybNFCGnome"
        ),
    ]
)
