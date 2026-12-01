// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "CPUTracker",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "CPUTracker", targets: ["CPUTracker"]),
        .executable(name: "cpu-tracker-scan", targets: ["cpu-tracker-scan"]),
    ],
    targets: [
        .target(name: "CLibProc"),
        .target(name: "ProcessCore", dependencies: ["CLibProc"]),
        .executableTarget(name: "CPUTracker", dependencies: ["ProcessCore"]),
        .executableTarget(name: "cpu-tracker-scan", dependencies: ["ProcessCore"]),
        .testTarget(name: "ProcessCoreTests", dependencies: ["ProcessCore"]),
    ]
)
