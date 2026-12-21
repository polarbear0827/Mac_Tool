// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MacTool",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "MacTool",
            path: "Sources/MacTool",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("ApplicationServices"),
            ]
        )
    ]
)
