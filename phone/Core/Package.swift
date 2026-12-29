// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "RideCore",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v13)],
    products: [.library(name: "RideCore", targets: ["RideCore"])],
    targets: [.target(name: "RideCore"), .testTarget(name: "RideCoreTests", dependencies: ["RideCore"], exclude: ["Fixtures"])]
)
