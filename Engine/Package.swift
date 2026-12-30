// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RemoteEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "RemoteCore", targets: ["RemoteCore"]),
        .library(name: "HostKit", targets: ["HostKit"])
    ],
    targets: [
        .target(name: "RemoteCore"),
        .target(name: "HostKit", dependencies: ["RemoteCore"]),
        .testTarget(name: "RemoteCoreTests", dependencies: ["RemoteCore", "HostKit"])
    ]
)
