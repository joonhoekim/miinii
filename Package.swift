// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "miinii",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SMCKit"),
        .target(name: "FanControl", dependencies: ["SMCKit"]),
        .executableTarget(name: "miinii", dependencies: ["SMCKit", "FanControl"]),
        .executableTarget(name: "miinii-fand", dependencies: ["SMCKit", "FanControl"]),
        .testTarget(name: "miiniiTests", dependencies: ["miinii"]),
        .testTarget(name: "FanControlTests", dependencies: ["FanControl"]),
    ]
)
