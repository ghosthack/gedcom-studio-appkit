// swift-tools-version: 6.0
// Gedcom Studio — native macOS port of gedcom-studio. See PORTING.md.
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "GedcomStudio",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Gedcom Studio", targets: ["GedcomStudio"]),
        .executable(name: "gedcom-shell", targets: ["gedcom-shell"]),
    ],
    targets: [
        .target(name: "GedcomJSON", swiftSettings: v5),
        .target(name: "GedcomClient", dependencies: ["GedcomJSON"], swiftSettings: v5),
        .target(name: "GedcomCore", swiftSettings: v5),
        .target(name: "GedcomShell", dependencies: ["GedcomCore"], swiftSettings: v5),
        .target(name: "GedcomDaemon", dependencies: ["GedcomJSON", "GedcomClient", "GedcomCore", "GedcomShell"],
                resources: [.copy("Resources/web")], swiftSettings: v5),
        .target(name: "GedcomStudioKit", dependencies: ["GedcomJSON", "GedcomClient"], swiftSettings: v5),
        .executableTarget(name: "GedcomStudio", dependencies: ["GedcomStudioKit"], swiftSettings: v5),
        .executableTarget(name: "gedcom-shell", dependencies: ["GedcomDaemon", "GedcomClient", "GedcomShell"], swiftSettings: v5),
        .testTarget(name: "GedcomJSONTests", dependencies: ["GedcomJSON"], swiftSettings: v5),
        .testTarget(name: "GedcomCoreTests", dependencies: ["GedcomCore"], resources: [.copy("fixtures")], swiftSettings: v5),
        .testTarget(name: "GedcomShellTests", dependencies: ["GedcomShell"], swiftSettings: v5),
        .testTarget(name: "GedcomDaemonTests", dependencies: ["GedcomDaemon", "GedcomClient"], swiftSettings: v5),
        .testTarget(name: "GedcomStudioKitTests", dependencies: ["GedcomStudioKit"], swiftSettings: v5),
    ]
)
