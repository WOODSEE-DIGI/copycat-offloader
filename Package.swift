// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CopyCatOffloader",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "CopyCatOffloader",
            path: "CopyCatOffloader"
        )
    ]
)
