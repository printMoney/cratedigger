// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CratediggerKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "CratediggerKit", targets: ["CratediggerKit"]),
        .executable(name: "cdctl", targets: ["cdctl"]),
    ],
    targets: [
        .target(name: "CratediggerKit", resources: [.process("Resources")]),
        .executableTarget(name: "cdctl", dependencies: ["CratediggerKit"]),
        .testTarget(
            name: "CratediggerKitTests",
            dependencies: ["CratediggerKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
