// swift-tools-version: 5.7
import PackageDescription

// Vendored from alexrel/AppUpdater 1.0.0. The published package asks for
// Swift tools 6.0 and macOS 14, so Xcode 14.2 cannot resolve it.
let package = Package(
    name: "AppUpdater",
    platforms: [.macOS(.v12)],
    products: [
        .library(name: "UpdaterCore", targets: ["UpdaterCore"])
    ],
    targets: [
        .target(name: "UpdaterCore")
    ]
)
