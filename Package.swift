// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NeutraIOS",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "NeutraIOS", targets: ["NeutraIOS"])
    ],
    targets: [
        .target(
            name: "NeutraIOS",
            path: "Sources/NeutraIOS"
        )
    ]
)