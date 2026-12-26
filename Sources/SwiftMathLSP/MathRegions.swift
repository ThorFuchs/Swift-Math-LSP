import SwiftMathLanguageService

/// A formula inside a document.
public struct MathRegion: Hashable, Sendable {
    /// The formula's source, without its delimiters, in UTF-16 offsets of the document.
    public let range: Range<Int>
    /// The style the delimiters ask for: display for `$$` or `\[`, inline otherwise.
    public let mode: MathMode
}

/// How a document holds formulas.
public enum MathDocumentKind: Sendable, Equatable {
    /// The whole document is one formula, such as a `.katex` file.
    case formula
    /// Markdown, or LaTeX, or HTML, with formulas between KaTeX's
    /// delimiters: `$$…$$`, `\[…\]`, `\(…\)`, `$…$`, and math environments
    /// such as `\begin{equation}…\end{equation}`.
    case delimited

    /// The kind for an LSP language identifier and a document URI.
    ///
    /// `katex`, `math` and `tex-math`, and files ending in `.katex`, hold one
    /// formula; everything else, such as `markdown` or `latex`, holds
    /// delimited formulas.
    public init(languageID: String, uri: String) {
        let lowercased = uri.lowercased()
        if ["katex", "math", "tex-math"].contains(languageID.lowercased()) || lowercased.hasSuffix(".katex") {
            self = .formula
        } else {
            self = .delimited
        }
    }
}

/// The markup around a document's formulas, which decides what is code.
enum MathMarkup: Sendable, Equatable {
    /// Markdown, including code blocks made by indentation.
    case markdown
    /// LaTeX: `%` comments and verbatim text instead of Markdown's code.
    case latex
    /// Anything else, such as HTML or plain text. Markdown's fences and code
    /// spans are code, but indentation means nothing.
    case other

    init(languageID: String, uri: String) {
        let language = languageID.lowercased(), uri = uri.lowercased()
        if ["markdown", "quarto", "rmd"].contains(language) {
            self = .markdown
        } else if ["latex", "tex", "plaintex"].contains(language) || uri.hasSuffix(".tex") || uri.hasSuffix(".ltx") {
            self = .latex
        } else if uri.hasSuffix(".md") || uri.hasSuffix(".markdown") {
            self = .markdown
        } else {
            self = .other
        }
    }
}

/// Finds the formulas of a document, as KaTeX's auto-render extension does.
///
/// This is a scan for editors that have no parser of their own. An app that
/// parses its documents knows its formulas better, and can open each one as a
/// document of its own with the language `katex`.
///
/// Code is skipped: fenced code blocks and inline code spans in Markdown, and
/// HTML comments. A backslash escapes a dollar sign. A single `$` opens inline
/// math only when a closing `$` follows in the same paragraph, and `$`
/// followed by a space, or closed by one that a digit follows, does not open
/// one, so prices such as `$5 and $10` stay text.
///
/// The server also skips indented code blocks in Markdown files. In LaTeX
/// files it skips comments and verbatim text, reads backticks as quotation
/// marks, and takes every unescaped `$` as math.
public enum MathRegions {
    /// Environments that auto-render renders whole, delimiters included.
    /// KaTeX 0.19.1 has no `multline`, so it stays text.
    static let environments = ["equation", "equation*", "align", "align*", "alignat", "alignat*",
                               "gather", "gather*", "CD"]

    /// LaTeX environments whose content is not typeset as LaTeX.
    static let verbatimEnvironments = ["verbatim", "verbatim*", "Verbatim", "lstlisting", "minted", "comment"]

    /// The formulas of a document.
    public static func find(in text: String, kind: MathDocumentKind) -> [MathRegion] {
        find(in: text, kind: kind, markup: .other)
    }

    static func find(in text: String, kind: MathDocumentKind, markup: MathMarkup) -> [MathRegion] {
        let units = Array(text.utf16)
        if kind == .formula { return [MathRegion(range: 0..<units.count, mode: .display)] }
        var scanner = MathScanner(units: units, markup: markup)
        return scanner.scan()
    }
}

private extension UInt16 {
    init(ascii scalar: Unicode.Scalar) { self = UInt16(scalar.value) }
    var isSpaceOrTab: Bool { self == 32 || self == 9 }
    var isDigit: Bool { self >= 48 && self <= 57 }
    var isLetter: Bool { (self >= 65 && self <= 90) || (self >= 97 && self <= 122) }
}

private struct MathScanner {
    let units: [UInt16]
    let markup: MathMarkup

    /// Whether the last line was blank or indented code, after which an
    /// indented line is code and not the rest of a paragraph.
    private var afterBlankLine = true
    /// Whether a list may still be open, whose items indent their text.
    private var inList = false

    private static let backslash = UInt16(ascii: "\\"), dollar = UInt16(ascii: "$"), backtick = UInt16(ascii: "`")
    private static let tilde = UInt16(ascii: "~"), quote = UInt16(ascii: ">"), percent = UInt16(ascii: "%")
    private static let openBrace = UInt16(ascii: "{"), closeBrace = UInt16(ascii: "}"), newline = UInt16(ascii: "\n")

    init(units: [UInt16], markup: MathMarkup) {
        self.units = units
        self.markup = markup
    }

    mutating func scan() -> [MathRegion] {
        var regions: [MathRegion] = []
        var i = 0
        while i < units.count {
            if markup != .latex, i == 0 || units[i - 1] == Self.newline {
                let end = skipCodeBlock(at: i)
                if end > i { i = end; continue }
            }
            switch units[i] {
            case Self.backtick where markup != .latex:
                let length = run(at: i)
                i = endOfCodeSpan(from: i + length, fence: length) ?? i + length
            case Self.percent where markup == .latex:
                i = endOfLine(from: i)
            case UInt16(ascii: "<") where markup != .latex && matches("<!--", at: i):
                i = firstIndex(of: "-->", from: i + 4).map { $0 + 3 } ?? i + 4
            case Self.backslash:
                if let region = delimitedFormula(at: i) {
                    regions.append(region.formula)
                    i = region.end
                } else {
                    i = (markup == .latex ? endOfVerbatim(at: i) : nil) ?? i + 2
                }
            case Self.dollar:
                if matches("$$", at: i) {
                    if let close = closing("$$", from: i + 2) {
                        regions.append(MathRegion(range: (i + 2)..<close, mode: .display))
                        i = close + 2
                    } else {
                        i += 2
                    }
                } else if let close = closingDollar(from: i + 1), isInlineFormula((i + 1)..<close) {
                    regions.append(MathRegion(range: (i + 1)..<close, mode: .inline))
                    i = close + 1
                } else {
                    i += 1
                }
            default:
                i += 1
            }
        }
        return regions
    }

    // MARK: Formulas

    /// `\[…\]`, `\(…\)` or a math environment starting at a backslash.
    private func delimitedFormula(at i: Int) -> (formula: MathRegion, end: Int)? {
        if matches("\\[", at: i), let close = closing("\\]", from: i + 2) {
            return (MathRegion(range: (i + 2)..<close, mode: .display), close + 2)
        }
        if matches("\\(", at: i), let close = closing("\\)", from: i + 2) {
            return (MathRegion(range: (i + 2)..<close, mode: .inline), close + 2)
        }
        if let (name, start) = environment(at: i), MathRegions.environments.contains(name) {
            let closer = "\\end{\(name)}"
            if let close = closing(closer, from: start) {
                let end = close + closer.utf16.count
                return (MathRegion(range: i..<end, mode: .display), end)
            }
        }
        return nil
    }

    /// Whether the text between two dollar signs is a formula.
    private func isInlineFormula(_ range: Range<Int>) -> Bool {
        guard let first = range.first, let last = range.last else { return false }
        // A dollar sign that isn't math is always escaped in LaTeX.
        if markup == .latex { return true }
        guard !units[first].isSpaceOrTab, units[first] != Self.newline, units[last] != 32 else { return false }
        // "$5 and $10": a closing $ followed by a digit is a price.
        return range.upperBound + 1 >= units.count || !units[range.upperBound + 1].isDigit
    }

    /// The next unescaped `closer`.
    private func closing(_ closer: String, from start: Int) -> Int? {
        let pattern = Array(closer.utf16)
        var j = start
        while j < units.count {
            if matches(pattern, at: j) { return j }
            j = next(after: j)
        }
        return nil
    }

    /// The `$` that closes inline math in the same paragraph. One inside
    /// braces belongs to a formula nested in `\text{…}`, unless no other
    /// follows: then a brace is missing and the first `$` closes.
    private func closingDollar(from start: Int) -> Int? {
        var depth = 0
        var nested: Int?
        var j = start
        while j < units.count {
            switch units[j] {
            case Self.dollar:
                if depth == 0 { return j }
                nested = nested ?? j
            case Self.openBrace: depth += 1
            case Self.closeBrace: depth = max(0, depth - 1)
            case Self.newline where isBlankLine(at: j + 1): return nested
            default: break
            }
            j = next(after: j)
        }
        return nested
    }

    /// The offset after a character of a formula: a backslash takes the next
    /// character with it, and a LaTeX comment ends with its line.
    private func next(after j: Int) -> Int {
        if units[j] == Self.backslash { return j + 2 }
        if markup == .latex, units[j] == Self.percent { return endOfLine(from: j) }
        return j + 1
    }

    // MARK: LaTeX

    /// The name of the environment that `\begin{name}` opens, and the offset
    /// of the closing brace.
    private func environment(at i: Int) -> (name: String, end: Int)? {
        guard matches("\\begin{", at: i) else { return nil }
        var j = i + 7
        while j < units.count, units[j] != Self.closeBrace, units[j] != Self.newline { j += 1 }
        guard j < units.count, units[j] == Self.closeBrace else { return nil }
        return (String(decoding: units[(i + 7)..<j], as: UTF16.self), j)
    }

    /// The end of a verbatim environment or a `\verb|…|` that starts here. An
    /// environment that isn't closed runs to the end of the document.
    private func endOfVerbatim(at i: Int) -> Int? {
        if let (name, start) = environment(at: i), MathRegions.verbatimEnvironments.contains(name) {
            let closer = "\\end{\(name)}"
            return firstIndex(of: closer, from: start).map { $0 + closer.utf16.count } ?? units.count
        }
        guard matches("\\verb", at: i) else { return nil }
        var j = i + 5
        if j < units.count, units[j] == UInt16(ascii: "*") { j += 1 }
        guard j < units.count, !units[j].isLetter, !units[j].isSpaceOrTab, units[j] != Self.newline else { return nil }
        return units[(j + 1)..<endOfLine(from: j)].firstIndex(of: units[j]).map { $0 + 1 }
    }

    // MARK: Markdown

    /// The end of the code block that starts with the line at `start`, or
    /// `start` when the line isn't code.
    private mutating func skipCodeBlock(at start: Int) -> Int {
        var j = start
        var quotes = 0, indent = 0, column = 0
        var hasMarker = false
        // The line's containers: block quotes and list items.
        while j < units.count {
            if units[j].isSpaceOrTab {
                indent += units[j] == 9 ? 4 : 1
                column += units[j] == 9 ? 4 : 1
                j += 1
            } else if units[j] == Self.quote, indent < 4 {
                quotes += 1
                j += 1
                if j < units.count, units[j] == 32 { j += 1 }
                indent = 0
                column = 0
            } else if indent < 4 || inList, let length = listMarker(at: j) {
                hasMarker = true
                inList = true
                j += length
                indent = 0
                column += length
            } else {
                break
            }
        }
        if isBlankLine(at: j) {
            afterBlankLine = true
            return start
        }
        if !hasMarker, afterBlankLine {
            if indent < 2 { inList = false }
            // Further lines of the block are still code.
            if markup == .markdown, indent >= 4, !inList { return endOfLine(from: j) }
        }
        afterBlankLine = false

        guard indent < 4 || inList || markup == .other, units[j] == Self.backtick || units[j] == Self.tilde else { return start }
        let fence = units[j], length = run(at: j)
        let endOfOpening = endOfLine(from: j)
        // "```x```" is a code span.
        guard length >= 3, fence == Self.tilde || !units[(j + length)..<endOfOpening].contains(fence) else { return start }
        var line = endOfOpening + 1
        while line < units.count {
            var k = line, lineQuotes = 0, lineIndent = 0
            while k < units.count, units[k].isSpaceOrTab || (units[k] == Self.quote && lineQuotes < quotes) {
                if units[k] == Self.quote {
                    lineQuotes += 1
                    lineIndent = 0
                    if k + 1 < units.count, units[k + 1] == 32 { k += 1 }
                } else {
                    lineIndent += units[k] == 9 ? 4 : 1
                }
                k += 1
            }
            // The block quote ends, and its code with it.
            if lineQuotes < quotes { return line }
            if k < units.count, units[k] == fence, lineIndent <= column + 3 {
                let closing = run(at: k)
                if closing >= length, isBlankLine(at: k + closing) { return endOfLine(from: k) }
            }
            line = endOfLine(from: k) + 1
        }
        return units.count
    }

    /// The length of a list item's marker, such as `-` or `12.`.
    private func listMarker(at i: Int) -> Int? {
        var j = i
        if [UInt16(ascii: "-"), UInt16(ascii: "+"), UInt16(ascii: "*")].contains(units[i]) {
            j += 1
        } else {
            while j < units.count, j - i < 9, units[j].isDigit { j += 1 }
            guard j > i, j < units.count, units[j] == UInt16(ascii: ".") || units[j] == UInt16(ascii: ")") else { return nil }
            j += 1
        }
        guard j == units.count || units[j].isSpaceOrTab || units[j] == Self.newline || units[j] == 13 else { return nil }
        return j - i
    }

    /// The end of a code span: the next run of exactly as many backticks in
    /// the same paragraph. A backslash is an ordinary character in code.
    private func endOfCodeSpan(from start: Int, fence: Int) -> Int? {
        var j = start
        while j < units.count {
            if units[j] == Self.backtick {
                let length = run(at: j)
                j += length
                if length == fence { return j }
            } else {
                if units[j] == Self.newline, isBlankLine(at: j + 1) { return nil }
                j += 1
            }
        }
        return nil
    }

    // MARK: Text

    /// How often the character at `i` repeats.
    private func run(at i: Int) -> Int {
        var j = i
        while j < units.count, units[j] == units[i] { j += 1 }
        return j - i
    }

    private func endOfLine(from i: Int) -> Int {
        units[min(i, units.count)...].firstIndex(of: Self.newline) ?? units.count
    }

    /// Whether only white space, and in Markdown block quote markers, is left
    /// of the line.
    private func isBlankLine(at i: Int) -> Bool {
        var j = i
        while j < units.count, units[j] != Self.newline {
            guard units[j].isSpaceOrTab || units[j] == 13 || (markup != .latex && units[j] == Self.quote) else { return false }
            j += 1
        }
        return true
    }

    private func matches(_ text: StaticString, at i: Int) -> Bool {
        let count = text.utf8CodeUnitCount
        guard i + count <= units.count else { return false }
        return text.withUTF8Buffer { bytes in (0..<count).allSatisfy { units[i + $0] == UInt16(bytes[$0]) } }
    }

    private func matches(_ pattern: [UInt16], at i: Int) -> Bool {
        guard i + pattern.count <= units.count else { return false }
        return pattern.indices.allSatisfy { units[i + $0] == pattern[$0] }
    }

    /// The next occurrence of `text`, escaped or not.
    private func firstIndex(of text: String, from start: Int) -> Int? {
        let pattern = Array(text.utf16)
        var j = start
        while j + pattern.count <= units.count {
            if matches(pattern, at: j) { return j }
            j += 1
        }
        return nil
    }
}
