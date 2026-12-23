// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Promptaway",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "PromptawayCore"),
        .executableTarget(name: "Promptaway", dependencies: ["PromptawayCore"]),
        // Started by VS Code, once per conversation. Kept separate so it stays small.
        .executableTarget(name: "PromptawayBridge"),
        // A plain executable, because XCTest and Swift Testing need full Xcode.
        .executableTarget(name: "PromptawayChecks", dependencies: ["PromptawayCore"]),
    ],
    swiftLanguageModes: [.v5]
)
