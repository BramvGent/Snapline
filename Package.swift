// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Snapline",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Snapline", targets: ["Snapline"])
    ],
    targets: [
        .executableTarget(name: "Snapline", resources: [.copy("Resources/snapline-upload.ts")])
    ]
)
