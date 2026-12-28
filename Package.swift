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
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"),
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
        .executableTarget(
            name: "Sufler", dependencies: ["CTinyASR", "CEcho", "Sparkle"],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]),
        .testTarget(name: "SuflerTests", dependencies: ["Sufler"]),
    ], swiftLanguageModes: [.v5], cxxLanguageStandard: .cxx20
)
