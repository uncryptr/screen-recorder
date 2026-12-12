// swift-tools-version:6.2
import Foundation
import PackageDescription

// x264 from Homebrew (`brew install x264`), linked statically so the app doesn't need it at run time.
let x264 = ProcessInfo.processInfo.environment["X264_PREFIX"] ?? "/opt/homebrew/opt/x264"

let package = Package(
    name: "ScreenRecorder",
    platforms: [.macOS(.v26)],
    targets: [
        .target(
            name: "X264Encoder",
            path: "Sources/X264Encoder",
            cSettings: [.unsafeFlags(["-I\(x264)/include"])]
        ),
        .executableTarget(
            name: "ScreenRecorder",
            dependencies: ["X264Encoder"],
            path: "Sources/ScreenRecorder",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags(["\(x264)/lib/libx264.a"]),
                .linkedFramework("AppKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
    ]
)
