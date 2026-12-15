// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Pounce",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Pounce", path: "Sources/Pounce")
    ]
)
