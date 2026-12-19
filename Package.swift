// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Tucklet",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Tucklet", targets: ["Tucklet"])],
    targets: [
        .target(name: "VisibilityShim", cSettings: [
            .define("TUCKLET_NATIVE_VISIBILITY", to: "1"),
            .unsafeFlags(["-fobjc-arc"])
        ]),
        .executableTarget(name: "Tucklet", dependencies: ["VisibilityShim"]),
        .testTarget(name: "TuckletTests", dependencies: ["Tucklet"])
    ]
)
