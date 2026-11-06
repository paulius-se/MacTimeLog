// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MacTimeLog",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacTimeLog", targets: ["MacTimeLog"]),
    ],
    targets: [
        // Pure logic: log parsing/writing, day timings, statistics, reports, preferences.
        .target(name: "MacTimeLogCore"),
        // SwiftUI/AppKit user interface.
        .executableTarget(name: "MacTimeLog", dependencies: ["MacTimeLogCore"]),
        .testTarget(name: "MacTimeLogCoreTests", dependencies: ["MacTimeLogCore"]),
    ]
)
