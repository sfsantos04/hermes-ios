// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HermesKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "HermesKit", targets: ["HermesKit"]),
    ],
    targets: [
        .target(name: "HermesKit", path: "Sources/HermesKit"),
        .testTarget(name: "HermesKitTests", dependencies: ["HermesKit"], path: "Tests/HermesKitTests"),
    ]
)
