// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "SnowCore",
    platforms: [.iOS("18.0"), .macOS("15.0")],
    products: [.library(name: "SnowCore", targets: ["SnowCore"])],
    targets: [
        .target(name: "SnowCore", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .testTarget(name: "SnowCoreTests", dependencies: ["SnowCore"]),
    ],
    swiftLanguageModes: [.v5]
)
