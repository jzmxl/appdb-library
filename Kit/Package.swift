// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "ShelfKit", platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "ShelfKit", targets: ["ShelfKit"])],
    targets: [.target(name: "ShelfKit"), .testTarget(name: "ShelfKitTests", dependencies: ["ShelfKit"], resources: [.copy("Fixtures")])])
