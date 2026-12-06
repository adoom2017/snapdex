// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Snapdex",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "SnapdexCore", targets: ["SnapdexCore"]),
        .executable(name: "SnapdexApp", targets: ["SnapdexApp"])
    ],
    targets: [
        .target(
            name: "SnapdexCore",
            linkerSettings: [
                .linkedFramework("CoreServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon")
            ]
        ),
        .executableTarget(
            name: "SnapdexApp",
            dependencies: ["SnapdexCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("CoreServices"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "SnapdexTests",
            dependencies: ["SnapdexCore"]
        )
    ]
)
