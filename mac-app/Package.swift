// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "XmRip",
    platforms: [.macOS(.v14)],
    targets: [
        // Protocole MDR et liaison Bluetooth, sans interface : testable avec `swift test`.
        .target(name: "XmRipKit"),
        .executableTarget(name: "XmRip", dependencies: ["XmRipKit"]),
        .testTarget(name: "XmRipKitTests", dependencies: ["XmRipKit"]),
    ]
)
