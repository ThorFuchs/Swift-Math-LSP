# Changelog

## Unreleased

### Changed

- Swift-LSP is required by version, 0.2.0 or later, instead of its main
  branch. The engine follows its main branch until 1.0.0-rc.2 is released.

### Added

- `katex-language-server`, a KaTeX language server over standard input and
  output: diagnostics, completion, signature help, hover, semantic tokens,
  matching delimiters and folding, for `.katex` files and for formulas in
  Markdown and LaTeX.
- `SwiftMathLSP`: the server as a library, and
  `MathLanguageServer.inProcess(options:)` for editors without server
  processes.
