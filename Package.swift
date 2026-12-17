// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SayThis",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "SayCore"),
        .executableTarget(name: "SayThis", dependencies: ["SayCore"]),
        .executableTarget(name: "SayCoreCheck", dependencies: ["SayCore"]),
    ]
)
