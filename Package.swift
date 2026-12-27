// swift-tools-version: 6.0

import Foundation
import PackageDescription

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let aec = root.appendingPathComponent(".vendor/aec3/src").path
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
        .target(
            name: "CEcho",
            cxxSettings: [
                .define("WEBRTC_MAC"), .define("WEBRTC_POSIX"), .define("WEBRTC_HAS_NEON"), .define("NDEBUG"),
                .unsafeFlags(["-I", aec, "-I", aec + "/base", "-I", aec + "/audio_processing",
                              "-I", aec + "/base/rtc_base", "-I", aec + "/api", "-I", aec + "/common_audio"])
            ],
            linkerSettings: [
                .unsafeFlags(["-L", root.appendingPathComponent(".vendor").path]),
                .linkedLibrary("sufler_aec"), .linkedLibrary("c++")
            ]),
        .executableTarget(name: "Sufler", dependencies: ["CTinyASR","CEcho"]),
        .testTarget(name: "SuflerTests", dependencies: ["Sufler"]),
    ], swiftLanguageModes: [.v5], cxxLanguageStandard: .cxx20
)
