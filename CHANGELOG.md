# Changelog

## 0.1.2

See the [0.1.2 release notes](Documentation/RELEASE-NOTES-0.1.2.md).

### Fixed

- Formulas that differ only in Unicode normalization, such as `é` typed as
  one character or as `e` with a combining accent, no longer share cached
  diagnostics. The second one was marked at the wrong place, and a quick fix
  could replace the wrong characters.
- Formulas are found in more Markdown documents. An indented closing fence,
  as in a list, no longer hides every formula after it, and neither do a
  single backtick or a code span that ends in a backslash.
- Code in longer fences, in indented code blocks and in HTML comments is no
  longer read as formulas, and `$\text{if $x$}$` is one formula.
- LaTeX files are read as LaTeX: backticks are quotation marks, comments and
  verbatim text are skipped, and `$ x $` is a formula.

## 0.1.1

See the [0.1.1 release notes](Documentation/RELEASE-NOTES-0.1.1.md).

### Fixed

- Swift-LSP 0.5.1 is required and resolved. The 0.1.0 tag still pinned
  Swift-LSP 0.5.0, so a server built from it wrote line 10 as `1e1`, which
  editors built on Rust's serde (Helix, Zed) reject.

## 0.1.0

The first release. See the [0.1.0 release notes](Documentation/RELEASE-NOTES-0.1.0.md).

### Fixed

- Positions on line 10, 20, … and other integers with trailing zeros reach
  every client: with Swift-LSP 0.5.1 they are no longer written as `1e1`,
  which editors built on Rust's serde (Helix, Zed) rejected.
- Large documents get answers: with the old Swift-LSP 0.2.0 and Swift-JSON
  1.12.1, semantic tokens for documents of about 150 formulas or more were
  never answered.
- `multline` is no longer treated as a math environment: KaTeX 0.19.1 has
  none, so its auto-render leaves it as text.

### Changed

- Swift Math Engine 1.0.1 (primes in every font) and Swift-LSP 0.5.1 are
  the minimum versions.
- An edit checks only the formulas it changed: diagnostics are cached per
  formula source and style. A keystroke in a Markdown file with 1,000
  formulas took about a second, during which hover and completion waited.
- `initialize` reports the server's name and version (`serverInfo`).

- Swift-LSP is required by version, 0.2.0 or later, and Swift Math Engine
  1.0.0-rc.2 or later, instead of their main branches.
- Swift Math Engine 1.0.0, its first stable release, or later is required. It reads Unicode input as
  KaTeX does and accepts more of KaTeX's input, so fewer formulas get a
  diagnostic. `MathRegion.display` is now `mode`, after the engine's
  `mode: MathMode`.

### Added

- Quick fixes (`textDocument/codeAction`): the command KaTeX's support
  table names instead of an unsupported one, such as `\vert` for
  `\arrowvert`, and up to three close spellings of an undefined command or
  macro, such as `\alpha` for `\alpah`.
- An outline (`textDocument/documentSymbol`) of the display formulas of a
  Markdown or LaTeX document, named by their `\tag` and source.
- Macros from `workspace/didChangeConfiguration`, under `katex.macros` or
  `macros`; open documents are checked again.
- `katex-language-server`, a KaTeX language server over standard input and
  output: diagnostics, completion, signature help, hover, semantic tokens,
  matching delimiters and folding, for `.katex` files and for formulas in
  Markdown and LaTeX.
- `SwiftMathLSP`: the server as a library, and
  `MathLanguageServer.inProcess(options:)` for editors without server
  processes.
