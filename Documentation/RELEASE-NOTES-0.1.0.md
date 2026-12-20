# Swift-Math-LSP 0.1.0

The first release of `katex-language-server`, a language server for KaTeX
formulas in `.katex` files and between KaTeX's delimiters in Markdown and
LaTeX. It checks formulas with Swift Math Engine's KaTeX 0.19.1 parser, so
an editor marks exactly what will not render.

```swift
.package(url: "https://github.com/ThorFuchs/Swift-Math-LSP.git", from: "0.1.0")
```

## What it does

- **Diagnostics** from the parser that renders, with KaTeX's message and the
  advice of KaTeX's support table for commands it doesn't support.
- **Quick fixes** for those commands (`\arrowvert` → `\vert`) and for
  misspelled commands and macros (`\alpah` → `\alpha`).
- **Completion** with snippet placeholders, **signature help**, **hover**
  with KaTeX's documentation, **semantic tokens**, matching delimiters and
  **folding**.
- An **outline** of a document's display formulas.
- **Macros** from the initialization options and from
  `workspace/didChangeConfiguration`.
- `SwiftMathLSP` runs the same server in-process, for editors on iOS.

## Fixes found in the audit before this release

- Integers such as line 10 are written as `10`, not `1e1`: editors built on
  Rust's serde (Helix, Zed) rejected those messages. This needs Swift-LSP
  0.5.1.
- Large documents: each edit checks only the formulas it changed, and
  semantic tokens of large documents are answered.

## Requirements

Swift tools 6.4; macOS 15, iOS 18 or Linux. Swift Math Engine 1.0.1 and
Swift-LSP 0.5.1 or later.
