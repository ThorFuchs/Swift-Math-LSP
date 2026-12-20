# Swift-Math-LSP 0.1.1

A patch release: `katex-language-server` now requires and resolves Swift-LSP
0.5.1.

```swift
.package(url: "https://github.com/ThorFuchs/Swift-Math-LSP.git", from: "0.1.1")
```

## Fixed

- The 0.1.0 tag still pinned Swift-LSP 0.5.0 in `Package.resolved`, so a
  server built from that tag wrote integers with trailing zeros, such as
  line 10, as `1e1`. Editors built on Rust's serde (Helix, Zed) reject such
  messages. Packages that depend on 0.1.0 already resolve Swift-LSP 0.5.1
  on their own; a server built from this repository needs this release.

## Requirements

Unchanged: Swift tools 6.4; macOS 15, iOS 18 or Linux; Swift Math Engine
1.0.1 and Swift-LSP 0.5.1 or later.
