// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DiveTap",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "divetap", targets: ["DiveTap"])],
    targets: [
        .executableTarget(name: "DiveTap"),
        .testTarget(name: "DiveTapTests", dependencies: ["DiveTap"]),
    ]
)
