// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AvenureKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "AvenureKit", targets: ["AvenureKit"])],
    targets: [
        .target(name: "AvenureKit", resources: [.process("Resources")], linkerSettings: [.linkedLibrary("sqlite3")]),
        .testTarget(name: "AvenureKitTests", dependencies: ["AvenureKit"]),
    ]
)
