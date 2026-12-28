// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "JarvisCore", platforms: [.macOS(.v13), .iOS("26.0")],
    products: [.library(name: "JarvisCore", targets: ["JarvisCore"])],
    targets: [.systemLibrary(name: "CSQLite", path: "CSQLite", pkgConfig: "sqlite3",
                             providers: [.apt(["libsqlite3-dev"])]),
              .target(name: "JarvisCore", dependencies: [
                .target(name: "CSQLite", condition: .when(platforms: [.linux]))
              ], path: "Core"),
              .testTarget(name: "CoreTests", dependencies: ["JarvisCore"], path: "Tests/CoreTests")])
