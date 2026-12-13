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
        // Until the language service is in a release of the engine.
        .package(url: "https://github.com/ThorFuchs/Swift-Math-Engine.git", branch: "claude/gallery-playground"),
        // The server side of Swift-LSP is not in a release yet (0.1.0 has
        // only the client), so it is a branch dependency.
        .package(url: "https://github.com/ThorFuchs/Swift-LSP.git", branch: "claude/server-side"),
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
