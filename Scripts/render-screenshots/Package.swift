// swift-tools-version: 5.9
import PackageDescription

// Dev-only: renders the README screenshots offscreen with FAKE data. Not part of the app or CI.
//   swift run --package-path Scripts/render-screenshots render docs/screenshots
//   swift run --package-path Scripts/render-screenshots render guide   (Guide + What's New pages, see main.swift)
let package = Package(
    name: "render-screenshots",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../AgentsMonitorKit"),
        .package(url: "https://github.com/roypadina/PadinaDesignSystem", exact: "0.1.6")  // the app's version (AgentsMonitor.xcodeproj)
    ],
    targets: [
        .executableTarget(
            name: "render",
            dependencies: [.product(name: "AgentsMonitorKit", package: "AgentsMonitorKit"), "PadinaDesignSystem"]
        ),
        // The guide kit's tests (state, window, the app's pages) against the app sources the renderer compiles:
        //   swift test --package-path Scripts/render-screenshots
        .testTarget(name: "GuideKitTests", dependencies: ["render"])
    ]
)
