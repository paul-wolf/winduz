// swift-tools-version:5.9
import PackageDescription

let packageRoot = String(#filePath.dropLast("/Package.swift".count))

let package = Package(
    name: "Winduz",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Winduz", targets: ["Winduz"]),
        .executable(name: "wz", targets: ["WinduzCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
    ],
    targets: [
        .target(name: "WinduzCore", path: "Sources/WinduzCore"),
        .executableTarget(
            name: "Winduz",
            dependencies: ["WinduzCore"],
            path: "Sources/Winduz",
            exclude: ["Info.plist"],
            // A bare executable has no bundle to hold an Info.plist, so embed it.
            // Without NSAppleEventsUsageDescription macOS refuses Automation
            // (controlling Finder) without even asking.
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                "-Xlinker", packageRoot + "/Sources/Winduz/Info.plist",
            ])]
        ),
        .executableTarget(
            name: "WinduzCLI",
            dependencies: [
                "WinduzCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            path: "Sources/WinduzCLI"
        ),
    ]
)
