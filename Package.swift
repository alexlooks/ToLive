// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ToLive",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "ToLive", targets: ["ToLive"])
    ],
    targets: [
        .executableTarget(
            name: "ToLive",
            path: "Sources/ToLive"
        )
    ]
)
