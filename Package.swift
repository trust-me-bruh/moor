// swift-tools-version: 6.0
import PackageDescription

// Only for running the tests, with ./test.sh. build.sh makes the app.
let package = Package(
    name: "Moor",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "Moor", path: "Sources"),
        .testTarget(name: "MoorTests", dependencies: ["Moor"], path: "Tests"),
    ],
    swiftLanguageModes: [.v5]
)
