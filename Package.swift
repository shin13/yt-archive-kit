// Path: Package.swift
// Brief: Define the SwiftPM workspace for YTKCore, YTKUI, and the YTK macOS executable.

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "YTK",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "YTKCore", targets: ["YTKCore"]),
        .library(name: "YTKUI", targets: ["YTKUI"]),
        .executable(name: "YTK", targets: ["YTKApp"]),
    ],
    targets: [
        .target(
            name: "YTKCore",
            path: "Sources/YTKCore"
        ),
        .target(
            name: "YTKUI",
            dependencies: ["YTKCore"],
            path: "Sources/YTKUI"
        ),
        .executableTarget(
            name: "YTKApp",
            dependencies: ["YTKCore", "YTKUI"],
            path: "Sources/YTKApp"
        ),
        .testTarget(
            name: "YTKCoreTests",
            dependencies: ["YTKCore"],
            path: "Tests/YTKCoreTests"
        ),
    ]
)
