# Changelog

## Unreleased

### Changed

- Swift-LSP is required by version, 0.2.0 or later, and Swift Math Engine
  1.0.0-rc.2 or later, instead of their main branches.
- Swift Math Engine 1.0.0, its first stable release, or later is required. It reads Unicode input as
  KaTeX does and accepts more of KaTeX's input, so fewer formulas get a
  diagnostic. `MathRegion.display` is now `mode`, after the engine's
  `mode: MathMode`.

### Added

- `katex-language-server`, a KaTeX language server over standard input and
  output: diagnostics, completion, signature help, hover, semantic tokens,
  matching delimiters and folding, for `.katex` files and for formulas in
  Markdown and LaTeX.
- `SwiftMathLSP`: the server as a library, and
  `MathLanguageServer.inProcess(options:)` for editors without server
  processes.
