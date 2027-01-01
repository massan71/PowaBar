// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PowaBar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "PowaBar",
            path: "Sources/PowaBar",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .testTarget(
            name: "PowaBarTests",
            dependencies: ["PowaBar"],
            path: "Tests/PowaBarTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
