// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Stuck",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Stuck", targets: ["Stuck"])
    ],
    targets: [
        .executableTarget(
            name: "Stuck",
            path: "Sources/Stuck"
        )
    ]
)
