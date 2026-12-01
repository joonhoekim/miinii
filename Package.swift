// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "miinii",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "miinii"),
        .testTarget(name: "miiniiTests", dependencies: ["miinii"]),
    ]
)
