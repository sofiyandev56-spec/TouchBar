// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TouchBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "TouchBar", targets: ["TouchBar"])
    ],
    targets: [
        .executableTarget(
            name: "TouchBar",
            path: "Sources/TouchBar",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "TouchBarTests",
            dependencies: ["TouchBar"],
            path: "Tests/TouchBarTests"
        )
    ]
)
