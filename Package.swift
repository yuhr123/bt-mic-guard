// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "bt-mic-guard",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "bt-mic-guard",
            path: "Sources",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("Foundation")
            ]
        )
    ]
)
