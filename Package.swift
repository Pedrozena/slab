// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Slab",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Slab", targets: ["SlabApp"]),
        .executable(name: "SlabLauncher", targets: ["SlabLauncher"]),
    ],
    targets: [
        // Shared logic. Foundation only, because the launcher links it and must stay tiny.
        .target(name: "SlabKit"),
        // The executable copied into every shortcut. It prepares the data folder and execs the real app.
        .executableTarget(name: "SlabLauncher", dependencies: ["SlabKit"]),
        // The SwiftUI app (and its command line interface).
        .executableTarget(name: "SlabApp", dependencies: ["SlabKit"]),
        .testTarget(name: "SlabKitTests", dependencies: ["SlabKit"]),
    ]
)
