// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SiftCore",
    platforms: [.iOS("26.0"), .macOS("15.0")],
    products: [.library(name: "SiftCore", targets: ["SiftCore"])],
    targets: [
        .target(name: "SiftCore"),
        // Fixtures/build2: a builds 1-2 store (seed data only), read by path in StoreMigrationTests.
        .testTarget(name: "SiftCoreTests", dependencies: ["SiftCore"], exclude: ["Fixtures"]),
    ]
)
