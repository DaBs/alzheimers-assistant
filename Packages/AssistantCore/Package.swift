// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AssistantCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AssistantCore", targets: ["AssistantCore"])
    ],
    targets: [
        .target(name: "AssistantCore"),
        .testTarget(name: "AssistantCoreTests", dependencies: ["AssistantCore"]),
    ]
)
