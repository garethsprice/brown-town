// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BrownTownCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "BrownTownCore", targets: ["BrownTownCore"])],
    targets: [
        .target(name: "BrownTownCore"),
        .testTarget(name: "BrownTownCoreTests", dependencies: ["BrownTownCore"]),
    ]
)
