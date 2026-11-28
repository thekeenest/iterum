// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Iterum",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "IterumApp", targets: ["IterumApp"]),
        .executable(name: "iterum", targets: ["iterum"]),
        .library(name: "IterumCore", targets: ["IterumCore"]),
    ],
    targets: [
        .target(
            name: "IterumCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "IterumApp",
            dependencies: ["IterumCore"],
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .executableTarget(
            name: "iterum",
            dependencies: ["IterumCore"]
        ),
        .executableTarget(
            name: "iterum-bench",
            dependencies: ["IterumCore"]
        ),
        .testTarget(
            name: "IterumCoreTests",
            dependencies: ["IterumCore"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
