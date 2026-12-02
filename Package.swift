// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PaperlessNative",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(
            name: "PaperlessNative",
            path: "Sources/PaperlessNative",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
