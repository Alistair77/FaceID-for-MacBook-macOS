// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "facelock",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "facelock",
            path: "Sources/facelock",
            // Embeds Info.plist so macOS shows a camera-permission prompt for this command-line tool.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                                           "-Xlinker", "__info_plist", "-Xlinker", "Info.plist"])]
        )
    ],
    swiftLanguageModes: [.v5]
)
