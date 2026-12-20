// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RedOS",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "RedOS", targets: ["RedOS"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0"),
        .package(url: "https://github.com/argmaxinc/WhisperKit", from: "1.2.0"),
    ],
    targets: [
        .target(name: "RedOSCore"),
        .target(name: "RedOSActions", dependencies: ["RedOSCore"]),
        .target(name: "RedOSVoice", dependencies: [.product(name: "WhisperKit", package: "WhisperKit")]),
        .target(name: "RedOSWakeWord", dependencies: ["RedOSVoice"]),
        .executableTarget(
            name: "RedOS",
            dependencies: [
                "RedOSCore", "RedOSActions", "RedOSVoice", "RedOSWakeWord",
                .product(name: "Sparkle", package: "Sparkle"),
            ]
        ),
        .executableTarget(name: "RedOSEval", dependencies: ["RedOSCore", "RedOSActions"]),
        .testTarget(
            name: "RedOSCoreTests", dependencies: ["RedOSCore", "RedOSActions", "RedOSVoice", "RedOSWakeWord"],
            exclude: ["Fixtures"]
        ),
    ]
)
