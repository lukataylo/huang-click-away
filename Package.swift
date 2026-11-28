// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "ClickAway",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ClickAway", targets: ["ClickAway"])],
    targets: [
        .executableTarget(name: "ClickAway", path: "App", resources: [.copy("Resources/Skills")])
    ],
    swiftLanguageModes: [.v5]
)
