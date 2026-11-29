// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LensDeck",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "CVirtualDisplay", path: "Sources/CVirtualDisplay",
                linkerSettings: [.linkedFramework("CoreGraphics")]),
        .executableTarget(name: "LensDeck", dependencies: ["CVirtualDisplay"], path: "Sources/LensDeck",
                          linkerSettings: [.linkedFramework("ScreenCaptureKit"), .linkedFramework("Carbon")]),
        .testTarget(name: "LensDeckTests", dependencies: ["LensDeck"], path: "Tests/LensDeckTests"),
    ]
)
