// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Vitals",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "VitalsCore",
            targets: ["VitalsCore"]
        ),
        .executable(
            name: "VitalsApp",
            targets: ["VitalsApp"]
        )
    ],
    targets: [
        .target(
            name: "VitalsCore"
        ),
        .executableTarget(
            name: "VitalsApp",
            dependencies: ["VitalsCore"]
        ),
        .testTarget(
            name: "VitalsCoreTests",
            dependencies: ["VitalsCore"]
        )
    ]
)
