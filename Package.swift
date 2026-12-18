// swift-tools-version: 6.2
import Foundation
import PackageDescription

/// The wake word runs on ONNX Runtime, whose Swift package (github.com/microsoft/onnxruntime-swift-package-manager)
/// and binaries (download.onnxruntime.ai) became unreachable in November 2026. `REDOS_ONNXRUNTIME=1` brings it back
/// once they are; without it RedOS builds with the wake word turned off ("Hey Red" reports it in Settings).
let withONNXRuntime = ProcessInfo.processInfo.environment["REDOS_ONNXRUNTIME"] == "1"
let onnxPackage: [Package.Dependency] = withONNXRuntime
    ? [.package(url: "https://github.com/microsoft/onnxruntime-swift-package-manager", exact: "1.24.2")]
    : []
let onnxProduct: [Target.Dependency] = withONNXRuntime
    ? [.product(name: "onnxruntime", package: "onnxruntime-swift-package-manager")]
    : []

let package = Package(
    name: "RedOS",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "RedOS", targets: ["RedOS"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0")
    ] + onnxPackage,
    targets: [
        .target(name: "RedOSCore"),
        .target(name: "RedOSActions", dependencies: ["RedOSCore"]),
        .target(name: "RedOSVoice"),
        .target(name: "RedOSWakeWord", dependencies: ["RedOSVoice"] + onnxProduct),
        .executableTarget(
            name: "RedOS",
            dependencies: [
                "RedOSCore", "RedOSActions", "RedOSVoice", "RedOSWakeWord",
                .product(name: "Sparkle", package: "Sparkle"),
            ]
        ),
        .executableTarget(name: "RedOSEval", dependencies: ["RedOSCore", "RedOSActions"]),
        .testTarget(name: "RedOSCoreTests", dependencies: ["RedOSCore", "RedOSActions", "RedOSWakeWord"]),
    ]
)
