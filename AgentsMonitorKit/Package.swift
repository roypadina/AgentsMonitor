// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AgentsMonitorKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(
            name: "AgentsMonitorKit",
            targets: ["AgentsMonitorKit"]
        ),
        .executable(name: "agents-monitor", targets: ["agents-monitor"]),
    ],
    targets: [
        .target(name: "AgentsMonitorKit"),
        .executableTarget(name: "agents-monitor", dependencies: ["AgentsMonitorKit"]),
        .testTarget(
            name: "AgentsMonitorKitTests",
            dependencies: ["AgentsMonitorKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
