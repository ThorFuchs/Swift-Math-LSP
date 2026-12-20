// swift-tools-version: 6.4
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

// A KaTeX language server. The editor support comes from Swift-Math-Engine's
// SwiftMathLanguageService, the protocol from Swift-LSP.
let package = Package(
    name: "Swift-Math-LSP",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "SwiftMathLSP", targets: ["SwiftMathLSP"]),
        .executable(name: "katex-language-server", targets: ["katex-language-server"]),
    ],
    dependencies: [
        // 1.0.1 draws primes at the right size in every font.
        .package(url: "https://github.com/ThorFuchs/Swift-Math-Engine.git", from: "1.0.1"),
        // 0.5.1 writes integers such as line 10 as 10, not 1e1.
        .package(url: "https://github.com/ThorFuchs/Swift-LSP.git", from: "0.5.1"),
    ],
    targets: [
        .target(
            name: "SwiftMathLSP",
            dependencies: [
                .product(name: "SwiftMathLanguageService", package: "Swift-Math-Engine"),
                .product(name: "SwiftLSP", package: "Swift-LSP"),
            ]
        ),
        .executableTarget(
            name: "katex-language-server",
            dependencies: [
                "SwiftMathLSP",
                .product(name: "SwiftLSP", package: "Swift-LSP"),
            ]
        ),
        .testTarget(
            name: "SwiftMathLSPTests",
            dependencies: [
                "SwiftMathLSP",
                .product(name: "SwiftLSP", package: "Swift-LSP"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
