// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "JarvisCore", platforms: [.macOS(.v13), .iOS("26.0")],
    products: [.library(name: "JarvisCore", targets: ["JarvisCore"])],
    targets: [.target(name: "JarvisCore", path: "Core"),
              .testTarget(name: "CoreTests", dependencies: ["JarvisCore"], path: "Tests/CoreTests")])
