// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Huanxian",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "HuanxianCore", targets: ["HuanxianCore"]),
        .executable(name: "huanxian", targets: ["Huanxian"]),
    ],
    targets: [
        .target(name: "HuanxianCore"),
        .executableTarget(
            name: "Huanxian",
            dependencies: ["HuanxianCore"]
        ),
        .testTarget(
            name: "HuanxianCoreTests",
            dependencies: ["HuanxianCore"]
        ),
    ]
)
