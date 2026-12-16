// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "kdeck", platforms: [.macOS(.v26), .iOS(.v18)],
    products: [.library(name: "KdeckKit", targets: ["KdeckKit"])],
    targets: [
        .target(name: "KdeckKit"),
        .executableTarget(name: "kdeck", dependencies: ["KdeckKit"], path: "Sources/Kdeck",
                          swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "KdeckKitTests", dependencies: ["KdeckKit"])
    ])
