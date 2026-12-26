# Swift-Math-LSP

A language server for [KaTeX](https://katex.org) formulas, written in Swift.
It checks formulas with [Swift-Math-Engine](https://github.com/ThorFuchs/Swift-Math-Engine)'s
KaTeX 0.19.1 parser and knows every command and environment KaTeX has, so any
editor that speaks the Language Server Protocol gets:

| Feature | What you see |
|---|---|
| Diagnostics | Parse errors at the right place, and commands KaTeX doesn't support |
| Completion | `\fr` → `\frac{…}{…}` with snippet placeholders; `\begin{` → environments; `\end{` closes the open one |
| Signature help | `\sqrt[#1]{#2}`, with the argument you are in |
| Hover | The command's section, an example, its arguments and KaTeX's notes |
| Semantic tokens | Functions, symbols, operators, delimiters, environments, text |
| Highlights | The matching brace, bracket, `\left`/`\right` or `\begin`/`\end` |
| Folding | Multi-line environments and display formulas |
| Quick fixes | The command KaTeX names instead of an unsupported one (`\arrowvert` → `\vert`), and close spellings of an unknown command (`\alpah` → `\alpha`) |
| Outline | The display formulas of a Markdown or LaTeX document, with their `\tag` |

It reads two kinds of documents:

- **Formula files**: the whole file is one formula. Files ending in `.katex`,
  or with the language id `katex`, `math` or `tex-math`.
- **Everything else**, such as Markdown and LaTeX: the formulas between
  KaTeX's delimiters `$…$`, `$$…$$`, `\(…\)`, `\[…\]`, and the environments
  `equation`, `align`, `alignat`, `gather` and `CD` (KaTeX has no `multline`). Code blocks,
  inline code and HTML comments are skipped, and `$5 and $10` is not a
  formula. In LaTeX files, comments and verbatim text are skipped instead,
  and every unescaped `$` is math.

An editor with its own Markdown parser doesn't need this scan: it can open
each formula as a document with the language id `katex`.

## Install

```bash
git clone https://github.com/ThorFuchs/Swift-Math-LSP.git
cd Swift-Math-LSP
swift build -c release
cp .build/release/katex-language-server /usr/local/bin/
```

It needs Swift 6.4 on macOS 15 or later, or Linux.

## Editor setup

The server talks over standard input and output and takes no arguments.

### Neovim

```lua
vim.lsp.config("katex", {
  cmd = { "katex-language-server" },
  filetypes = { "markdown", "tex", "katex" },
  init_options = { macros = { ["\\RR"] = "\\mathbb{R}" } },
})
vim.lsp.enable("katex")
vim.filetype.add({ extension = { katex = "katex" } })
```

### Helix

```toml
# languages.toml
[language-server.katex]
command = "katex-language-server"

[[language]]
name = "markdown"
language-servers = ["marksman", "katex"]
```

### Initialization options

| Option | Type | Meaning |
|---|---|---|
| `macros` | `{ "\\name": "expansion" }` | Macros for every document, like KaTeX's `macros` option |

The same macros can change while the server runs: send
`workspace/didChangeConfiguration` with `{"katex": {"macros": {…}}}` (or
`{"macros": {…}}`). They replace the macros of the initialization options,
and every open document is checked again.

## In-process use

On iOS an editor can't start a server process. `SwiftMathLSP` runs the same
server in your process, connected over Swift-LSP's in-memory transport:

```swift
import SwiftMathLSP

let (client, _) = try await MathLanguageServer.inProcess()
_ = try await client.initialize(InitializeRequest(
    rootURI: nil, capabilities: ClientCapabilities(), workspaceFolders: nil))
```

`client` is a Swift-LSP `LanguageServerConnection`, so it plugs into
`SwiftLSPEditor` like any other server.

If you only need the features and not the protocol, use
`SwiftMathLanguageService` from Swift-Math-Engine directly.

## License

Apache 2.0. KaTeX's command tables come from KaTeX 0.19.1 (MIT), through
Swift-Math-Engine.
