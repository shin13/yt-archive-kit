// Path: apps/macos/Package.swift
// Brief: Define the standalone SwiftUI mock app package.

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "YTArchiveKitDemo",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "ytak-demo", targets: ["YTArchiveKitDemo"]),
    ],
    targets: [
        .executableTarget(
            name: "YTArchiveKitDemo"
        ),
    ]
)
