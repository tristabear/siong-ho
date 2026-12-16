// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SiongHoCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SiongHoCore", targets: ["SiongHoCore"]),
    ],
    targets: [
        .target(name: "SiongHoCore"),
        .testTarget(name: "SiongHoCoreTests", dependencies: ["SiongHoCore"], resources: [.copy("Fixtures")]),
    ]
)
