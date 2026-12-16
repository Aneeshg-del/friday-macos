// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "FridayCore", platforms: [.macOS(.v14)], products: [.library(name: "FridayCore", targets: ["FridayCore"])], targets: [.target(name: "FridayCore", path: "Sources/Core"), .testTarget(name: "FridayCoreTests", dependencies: ["FridayCore"], path: "Tests/FridayCoreTests")])
