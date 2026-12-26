# Swift-Math-LSP 0.1.2

A patch release: errors are marked at the right place, and the server finds
formulas in Markdown and LaTeX documents that it missed before.

```swift
.package(url: "https://github.com/ThorFuchs/Swift-Math-LSP.git", from: "0.1.2")
```

## Fixed

- **Diagnostics at the wrong place.** `é` can be one character or `e` with a
  combining accent. Two formulas that differed only in that shared their
  diagnostics, so the second was marked at the wrong place, and a quick fix
  could replace the wrong characters.
- **Missed formulas in Markdown.** An indented closing fence, as in a list,
  hid every formula after it. A single backtick, or a code span that ends in
  a backslash, hid the formulas up to the next backtick.
- **Code read as formulas.** Code in longer fences, in indented code blocks
  and in HTML comments is skipped. `$\text{if $x$}$` is one formula.
- **LaTeX files are read as LaTeX.** Backticks are quotation marks, comments
  and verbatim text are skipped, and every unescaped `$` is math, so `$ x $`
  is a formula.

## Known limit

In a Markdown block quote, a display formula over several lines still
includes the `>` markers and can get errors for them.

## Compatibility

No public API changes. Requirements are unchanged: Swift tools 6.4; macOS 15,
iOS 18 or Linux; Swift Math Engine 1.0.1 and Swift-LSP 0.5.1 or later. The
tests also pass with Swift Math Engine 1.2.1 and Swift-LSP 0.6.0.
