// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "clusage-menubar",
    platforms: [.macOS(.v13)],   // v13 floor: SMAppService for Launch at Login
    dependencies: [
        // In-app updates. Linked into the app target only.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        .target(name: "ClusageCore"),
        .executableTarget(
            name: "ClusageMenubar",
            dependencies: ["ClusageCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [
                // build.sh embeds Sparkle.framework in Contents/Frameworks; SwiftPM's own
                // rpath only covers its build directory.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        .executableTarget(name: "ClusageTests", dependencies: ["ClusageCore"]),
    ]
)
