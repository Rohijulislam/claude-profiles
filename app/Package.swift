// swift-tools-version:5.9
import PackageDescription

// The app is a single executable target. scripts/build.sh wraps the binary in
// a .app bundle (Info.plist, icon, code signature), so no
// Xcode project is needed: `swift build` for development, build.sh to ship.
let package = Package(
    name: "ClaudeProfiles",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "ClaudeProfiles",
            path: "Sources/ClaudeProfiles"
        ),
        .testTarget(
            name: "ClaudeProfilesTests",
            dependencies: ["ClaudeProfiles"],
            path: "Tests/ClaudeProfilesTests"
        )
    ]
)
