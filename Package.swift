// swift-tools-version: 6.2
import Foundation
import PackageDescription

// With only the Command Line Tools selected, `swift test` does not load the Swift Testing macro plugin by itself, so
// it is named explicitly. With full Xcode selected (as on CI) the toolchain provides the plugin, and naming a second
// copy would conflict with it. So the flag is added only when the Command Line Tools are the active developer
// directory, and only if the plugin is really there.
let activeDeveloperDirectory = ProcessInfo.processInfo.environment["DEVELOPER_DIR"]
    ?? (try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"))
    ?? "/Library/Developer/CommandLineTools"
let commandLineToolsTestingMacros = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
let testingMacroSettings: [SwiftSetting] =
    activeDeveloperDirectory.hasPrefix("/Library/Developer/CommandLineTools")
        && FileManager.default.fileExists(atPath: commandLineToolsTestingMacros)
    ? [.unsafeFlags(["-Xfrontend", "-load-plugin-library", "-Xfrontend", commandLineToolsTestingMacros])]
    : []

let package = Package(
    name: "Zenith",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .library(
            name: "ZenithCore",
            targets: ["ZenithCore"]
        ),
        .executable(
            name: "Zenith",
            targets: ["ZenithApp"]
        ),
        // Loaded into /usr/bin/perl to read the system's Now Playing (see the target below). Never linked into the app.
        .library(
            name: "ZenithNowPlayingAdapter",
            type: .dynamic,
            targets: ["ZenithNowPlayingAdapter"]
        )
    ],
    dependencies: [],
    targets: [
        // Objective-C bridge for private display features (CGVirtualDisplay, Phase 3)
        .target(
            name: "ZenithDisplayPrivate",
            dependencies: [],
            path: "Sources/ZenithDisplayPrivate",
            publicHeadersPath: "include"
        ),
        // Configuration, processes and other ground-level code with no feature knowledge (no AppKit, no SwiftUI)
        .target(
            name: "ZenithFoundation",
            dependencies: [],
            path: "Sources/ZenithFoundation"
        ),
        // Core business logic, protocols and domain models
        .target(
            name: "ZenithCore",
            dependencies: [
                "ZenithFoundation",
                "ZenithDisplayPrivate"
            ],
            path: "Sources/ZenithCore"
        ),
        // Mocks, fakes and test defaults. Only test targets may depend on it.
        .target(
            name: "ZenithTestSupport",
            dependencies: [
                "ZenithFoundation",
                "ZenithCore"
            ],
            path: "Sources/ZenithTestSupport"
        ),
        // macOS application layer: Menu Bar, Windows, SwiftUI Views and the composition of them
        .target(
            name: "ZenithUI",
            dependencies: [
                "ZenithFoundation",
                "ZenithCore"
            ],
            path: "Sources/ZenithUI"
        ),
        // The executable: command line flags and NSApplication
        .executableTarget(
            name: "ZenithApp",
            dependencies: [
                "ZenithFoundation",
                "ZenithUI"
            ],
            path: "Sources/ZenithApp"
        ),
        // C-callable glue around the private MediaRemote framework. It runs inside a perl process, on its own, so it
        // uses the Swift 5 language mode: its state is guarded by one serial queue rather than by actor isolation.
        .target(
            name: "ZenithNowPlayingAdapter",
            dependencies: [],
            path: "Sources/ZenithNowPlayingAdapter",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Modern Swift Testing test suites (Tiers 1-4). Suite names are unique across the targets.
        .testTarget(
            name: "ZenithFoundationTests",
            dependencies: [
                "ZenithFoundation"
            ],
            path: "Tests/ZenithFoundationTests",
            swiftSettings: testingMacroSettings
        ),
        .testTarget(
            name: "ZenithCoreTests",
            dependencies: [
                "ZenithFoundation",
                "ZenithCore",
                "ZenithTestSupport"
            ],
            path: "Tests/ZenithCoreTests",
            swiftSettings: testingMacroSettings
        ),
        .testTarget(
            name: "ZenithUITests",
            dependencies: [
                "ZenithCore",
                "ZenithUI",
                "ZenithTestSupport"
            ],
            path: "Tests/ZenithUITests",
            swiftSettings: testingMacroSettings
        ),
        .testTarget(
            name: "ZenithIntegrationTests",
            dependencies: [
                "ZenithFoundation",
                "ZenithCore",
                "ZenithTestSupport"
            ],
            path: "Tests/ZenithIntegrationTests",
            swiftSettings: testingMacroSettings
        ),
        .testTarget(
            name: "ZenithArchitectureTests",
            path: "Tests/ZenithArchitectureTests",
            swiftSettings: testingMacroSettings
        )
    ]
)
