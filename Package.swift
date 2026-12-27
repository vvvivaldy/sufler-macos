// swift-tools-version: 6.0

import Foundation
import PackageDescription

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let package = Package(
    name: "Sufler",
    platforms: [.macOS("14.4")],
    products: [.executable(name: "Sufler", targets: ["Sufler"])],
    targets: [
        .target(
            name: "CTinyASR",
            linkerSettings: [
                .unsafeFlags(["-L", root.appendingPathComponent(".vendor").path]),
                .linkedLibrary("tinyasr"),
            ]),
        .executableTarget(name: "Sufler", dependencies: ["CTinyASR"]),
        .testTarget(name: "SuflerTests", dependencies: ["Sufler"]),
    ], swiftLanguageModes: [.v5]
)
