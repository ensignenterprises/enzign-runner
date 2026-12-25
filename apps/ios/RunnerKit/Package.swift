// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RunnerKit",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "RunnerCore", targets: ["RunnerCore"]),
        .library(name: "RunnerHealth", targets: ["RunnerHealth"]),
    ],
    targets: [
        // Foundation only, so it also builds and tests on Linux.
        .target(name: "RunnerCore"),
        // Empty where HealthKit doesn't exist.
        .target(name: "RunnerHealth", dependencies: ["RunnerCore"]),
        .testTarget(name: "RunnerCoreTests", dependencies: ["RunnerCore"]),
    ]
)
