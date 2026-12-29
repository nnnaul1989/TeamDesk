// swift-tools-version: 6.0
import PackageDescription

// Chiều phụ thuộc: UI → Core ← Platform. UI và Platform không biết nhau;
// chỉ App/TeamDeskApp.swift ghép hai bên lại.
let package = Package(
    name: "TeamDeskKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TeamDeskCore", targets: ["TeamDeskCore"]),
        .library(name: "TeamDeskPlatform", targets: ["TeamDeskPlatform"]),
        .library(name: "TeamDeskUI", targets: ["TeamDeskUI"]),
    ],
    targets: [
        .target(name: "TeamDeskCore"),
        .target(name: "TeamDeskPlatform", dependencies: ["TeamDeskCore"]),
        .target(name: "TeamDeskUI", dependencies: ["TeamDeskCore"]),
        .testTarget(name: "TeamDeskCoreTests", dependencies: ["TeamDeskCore"]),
        .testTarget(name: "TeamDeskPlatformTests", dependencies: ["TeamDeskPlatform"]),
        .testTarget(name: "TeamDeskUITests", dependencies: ["TeamDeskUI"]),
    ]
)
