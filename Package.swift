// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Shifter",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "Shifter", targets: ["Shifter"])
    ],
    targets: [
        .executableTarget(
            name: "Shifter",
            path: "Sources/Shifter",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreImage"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVKit"),
                .linkedFramework("QuickLookThumbnailing")
            ]
        )
    ]
)
