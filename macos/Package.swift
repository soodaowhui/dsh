// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DSHQuota",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "DSHQuota",
            path: "Sources/DSHQuota"
        )
    ]
)
