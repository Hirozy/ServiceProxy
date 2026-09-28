// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ServiceProxy",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "ServiceProxy", targets: ["ServiceProxy"])],
    targets: [
        .executableTarget(name: "ServiceProxy"),
        .testTarget(name: "ServiceProxyTests", dependencies: ["ServiceProxy"])
    ]
)
