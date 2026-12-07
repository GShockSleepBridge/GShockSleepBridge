// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GShockSleepCore",
    platforms: [.iOS(.v16)],
    products: [.library(name: "GShockSleepCore", targets: ["GShockSleepCore"])],
    targets: [
        .target(name: "GShockSleepCore", path: "Core"),
        .testTarget(name: "GShockSleepCoreTests", dependencies: ["GShockSleepCore"],
                    path: "Tests", resources: [.copy("Fixtures")])
    ]
)
