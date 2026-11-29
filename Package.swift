// swift-tools-version: 6.0
// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import PackageDescription

// Settings every target shares. Swift 6 language mode turns on complete strict concurrency checking.
// Warnings become errors in scripts/build-app and CI (-warnings-as-errors), not here, so a newer
// toolchain's new warning never stops a contributor's first build.
let strict: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

// Code mode's runner carries what it needs inside its own binary, because App Sandbox lets it read
// no file: an Info.plist (a sandboxed executable outside a bundle is stopped at launch without a
// bundle identifier) and the acorn parser. `-sectcreate` links each file in as a section.
let runnerSections: [String] = [
    ("__info_plist", "resources/Script-Info.plist"),
    ("__acorn", "vendor/acorn/acorn.js"),
].flatMap { section, file in
    [
        "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", section, "-Xlinker",
        "\(Context.packageDirectory)/\(file)",
    ]
}

let package = Package(
    name: "computer-use",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "computer", targets: ["computer"]),
        .executable(name: "Host", targets: ["Host"]),
        .executable(name: "Practice", targets: ["Practice"]),
        .executable(name: "Script", targets: ["Script"]),
        .executable(name: "Desk", targets: ["Desk"]),
    ],
    // One dependency: Sparkle, the standard macOS updater (EdDSA-signed appcasts). Its binary
    // target carries a checksum, and the exact pin is recorded in Package.resolved.
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .target(name: "Wire", swiftSettings: strict),
        .target(name: "Core", dependencies: ["Wire"], swiftSettings: strict),
        .target(name: "Engine", dependencies: ["Core", "Wire"], swiftSettings: strict),
        .executableTarget(
            name: "Host",
            dependencies: ["Engine", "Core", "Wire", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: strict,
            // The app carries Sparkle.framework in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "computer", dependencies: ["Wire"], swiftSettings: strict),
        .executableTarget(name: "Practice", swiftSettings: strict),
        // The agent desk's display holder (development builds, opt-in). Its display classes are
        // looked up at run time from Objective-C, so nothing links against them.
        .target(name: "DeskDisplay", cSettings: [.unsafeFlags(["-fobjc-arc"])]),
        .executableTarget(name: "Desk", dependencies: ["DeskDisplay", "Core", "Wire"], swiftSettings: strict),
        .executableTarget(
            name: "Script", dependencies: ["Wire"], swiftSettings: strict,
            linkerSettings: [.unsafeFlags(runnerSections), .linkedFramework("JavaScriptCore")]),

        .testTarget(name: "WireTests", dependencies: ["Wire"], swiftSettings: strict),
        .testTarget(name: "CoreTests", dependencies: ["Core", "Wire"], swiftSettings: strict),
        .testTarget(
            name: "EngineTests",
            dependencies: ["Engine", "Core", "Wire"],
            exclude: ["Replies", "Goldens"],
            swiftSettings: strict
        ),
        .testTarget(name: "HostTests", dependencies: ["Host", "computer", "Core", "Wire"], swiftSettings: strict),
        .testTarget(name: "computerTests", dependencies: ["computer", "Wire"], swiftSettings: strict),
        .testTarget(name: "ScriptTests", dependencies: ["Script", "Host", "Core", "Wire"], swiftSettings: strict),
    ]
)
