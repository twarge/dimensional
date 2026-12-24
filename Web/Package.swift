// swift-tools-version: 6.0
// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC
//
// Dimensional's core and its kernel as one WebAssembly module, for a web page: see README.md. Sources/DimensionalCore
// is the app's own Sources/Core. What it imports of Apple's that swift.org's toolchain has not got for WebAssembly,
// the modules of the same names here stand in for, with as much of each as the core asks for.
import PackageDescription

let standIns: [Target.Dependency] = [
    "Foundation", "simd", "os", "CryptoKit", "Compression", "zlib", "CoreGraphics", "CoreText", "ImageIO",
]
let small: [SwiftSetting] = [.unsafeFlags(["-Osize"], .when(configuration: .release))]

let package = Package(
    name: "DimensionalWeb",
    targets: [
        .target(name: "Foundation", swiftSettings: small),
        .target(name: "simd", dependencies: ["Foundation"]),
        .target(name: "os"),
        .target(name: "CryptoKit", dependencies: ["Foundation"]),
        .target(name: "Compression"),
        .target(name: "zlib"),
        .target(name: "CoreGraphics", dependencies: ["Foundation"]),
        .target(name: "CoreText", dependencies: ["CoreGraphics"]),
        .target(name: "ImageIO", dependencies: ["CoreGraphics"]),
        .target(name: "DimensionalKernel", publicHeadersPath: "include"),
        .target(
            name: "DimensionalCore", dependencies: ["DimensionalKernel"] + standIns,
            // Threads with deep stacks, what is handed to another thread, the settings two of someone's machines
            // share, and FreeCAD's documents.
            exclude: ["Core/DeepStack.swift", "Core/NewestHandOff.swift", "Core/SettingsSync.swift", "Core/FCStd"],
            swiftSettings: small
        ),
        .executableTarget(
            name: "Engine", dependencies: ["DimensionalCore"],
            swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-parse-as-library"])],
            linkerSettings: [.unsafeFlags([
                "-Xclang-linker", "-mexec-model=reactor", "-L.build/kernel", "-ldimensional_kernel_web",
                "-Xlinker", "-z", "-Xlinker", "stack-size=16777216", "-Xlinker", "--stack-first",
                "-Xlinker", "--global-base=16777216",
            ])]
        ),
    ],
    swiftLanguageModes: [.v6]
)
