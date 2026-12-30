// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RemoteEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "RemoteCore", targets: ["RemoteCore"]),
        .library(name: "HostKit", targets: ["HostKit"]),
        .executable(name: "drift-status", targets: ["DriftStatus"])
    ],
    targets: [
        .target(name: "RemoteCore"),
        .target(name: "HostKit", dependencies: ["RemoteCore"]),
        .executableTarget(name: "DriftStatus", dependencies: ["HostKit", "RemoteCore"]),
        .testTarget(name: "RemoteCoreTests", dependencies: ["RemoteCore", "HostKit"])
    ]
)
