// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RedOS",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "RedOS", targets: ["RedOS"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0")
    ],
    targets: [
        .target(name: "RedOSCore"),
        .target(name: "RedOSActions", dependencies: ["RedOSCore"]),
        .target(name: "RedOSVoice"),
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
