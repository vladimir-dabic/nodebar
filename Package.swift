// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "Nodebar",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Nodebar", targets: ["Nodebar"]),
        .executable(name: "nodebar-scan", targets: ["nodebar-scan"]),
    ],
    targets: [
        .target(name: "CLibProc"),
        .target(name: "ProcessCore", dependencies: ["CLibProc"]),
        .executableTarget(name: "Nodebar", dependencies: ["ProcessCore"]),
        .executableTarget(name: "nodebar-scan", dependencies: ["ProcessCore"]),
        .testTarget(name: "ProcessCoreTests", dependencies: ["ProcessCore"]),
    ]
)
