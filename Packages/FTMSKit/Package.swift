// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FTMSKit",
    platforms: [
        .iOS(.v18),
        // The Mac runner runs `swift test` on this package before the archive.
        .macOS(.v15),
    ],
    products: [
        .library(name: "FTMSKit", targets: ["FTMSKit"]),
    ],
    targets: [
        // Swift standard library only. No Foundation, no CoreBluetooth, so the
        // Linux job compiles and tests every source file.
        .target(name: "FTMSKit"),
        .testTarget(
            name: "FTMSKitTests",
            dependencies: ["FTMSKit"],
            exclude: ["Fixtures"]
        ),
    ]
)
