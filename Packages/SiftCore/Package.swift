// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SiftCore",
    platforms: [.iOS("26.0"), .macOS("15.0")],
    products: [.library(name: "SiftCore", targets: ["SiftCore"])],
    targets: [
        .target(name: "SiftCore"),
        .testTarget(name: "SiftCoreTests", dependencies: ["SiftCore"]),
    ]
)
