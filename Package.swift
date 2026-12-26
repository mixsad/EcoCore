// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "EcoCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "EcoCore", targets: ["EcoCoreApp"]),
        .executable(name: "eco-bench", targets: ["EcoBench"]),
        .library(name: "EcoCoreKit", targets: ["EcoCoreKit"])
    ],
    targets: [
        .target(
            name: "CProc",
            path: "Sources/CProc",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("IOKit")
            ]
        ),
        .target(
            name: "EcoCoreKit",
            dependencies: ["CProc"],
            path: "Sources/EcoCoreKit",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "EcoCoreApp",
            dependencies: ["EcoCoreKit"],
            path: "Sources/EcoCoreApp"
        ),
        .executableTarget(
            name: "EcoBench",
            dependencies: ["EcoCoreKit", "CProc"],
            path: "Sources/EcoBench"
        ),
        .testTarget(
            name: "EcoCoreKitTests",
            dependencies: ["EcoCoreKit", "CProc"],
            path: "Tests/EcoCoreKitTests"
        )
    ]
)