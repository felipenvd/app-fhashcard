// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Recall",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Recall", targets: ["Recall"])],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21"),
        .package(url: "https://github.com/open-spaced-repetition/swift-fsrs.git", exact: "6.0.0"),
        .package(url: "https://github.com/facebook/zstd.git", exact: "1.5.7")
    ],
    targets: [
        .target(name: "RecallCore", dependencies: [
            .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            .product(name: "FSRS", package: "swift-fsrs"),
            .product(name: "libzstd", package: "zstd")
        ]),
        .executableTarget(name: "Recall", dependencies: ["RecallCore"], resources: [.process("Resources")]),
        .testTarget(name: "RecallCoreTests", dependencies: ["RecallCore"], resources: [.copy("Fixtures")])
    ]
)
