// swift-tools-version:5.9
import PackageDescription

// Logic-only package so the scoring tests can run without Xcode.
// The iOS app compiles these same files. Open BestFace.xcodeproj to run the app.
let package = Package(
    name: "BestFaceCore",
    products: [
        .library(name: "BestFaceCore", targets: ["BestFaceCore"])
    ],
    targets: [
        .target(name: "BestFaceCore"),
        .testTarget(name: "BestFaceCoreTests", dependencies: ["BestFaceCore"])
    ]
)
