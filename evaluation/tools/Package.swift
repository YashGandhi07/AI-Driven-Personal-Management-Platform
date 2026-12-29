// swift-tools-version: 6.2
import PackageDescription

let package = Package(name: "tools", platforms: [.macOS(.v26)], dependencies: [.package(path: "../../AvenureKit")], targets: [
    .executableTarget(name: "talk", dependencies: ["AvenureKit"], swiftSettings: [.defaultIsolation(MainActor.self)]),
    .executableTarget(name: "food", dependencies: ["AvenureKit"]),
])
