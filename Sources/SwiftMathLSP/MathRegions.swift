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

/// Finds the formulas of a document, as KaTeX's auto-render extension does.
///
/// Code is skipped: fenced code blocks and inline code spans in Markdown. A
/// backslash escapes a dollar sign. A single `$` opens inline math only when
/// a closing `$` follows on the same paragraph, and `$` followed by a space or
/// a digit after a space does not open one, so prices such as `$5 and $10`
/// stay text.
public enum MathRegions {
    /// Environments that auto-render renders whole, delimiters included.
    /// KaTeX 0.19.1 has no `multline`, so it stays text.
    static let environments = ["equation", "equation*", "align", "align*", "alignat", "alignat*",
                               "gather", "gather*", "CD"]

    /// The formulas of a document.
    public static func find(in text: String, kind: MathDocumentKind) -> [MathRegion] {
        let units = Array(text.utf16)
        if kind == .formula { return [MathRegion(range: 0..<units.count, mode: .display)] }
        var regions: [MathRegion] = []
        var i = 0
        var lineStart = true
        let n = units.count
        func at(_ k: Int, _ s: String) -> Bool {
            let pattern = Array(s.utf16)
            guard k + pattern.count <= n else { return false }
            return Array(units[k..<(k + pattern.count)]) == pattern
        }
        func find(_ s: String, from k: Int, stopAtBlankLine: Bool = false) -> Int? {
            var j = k
            while j < n {
                if units[j] == 92 { // backslash escapes the next character
                    if at(j, s) { return j }
                    j += 2
                    continue
                }
                if stopAtBlankLine, units[j] == 10, j + 1 < n, units[j + 1] == 10 { return nil }
                if stopAtBlankLine, units[j] == 10, j + 2 < n, units[j + 1] == 13, units[j + 2] == 10 { return nil }
                if at(j, s) { return j }
                j += 1
            }
            return nil
        }
        while i < n {
            let u = units[i]
            // Fenced code blocks: ``` or ~~~ at the start of a line.
            if lineStart, at(i, "```") || at(i, "~~~") {
                let fence = at(i, "```") ? "```" : "~~~"
                var j = i + 3
                while j < n, units[j] != 10 { j += 1 }
                var close: Int?
                var k = j
                while k < n {
                    if units[k] == 10, at(k + 1, fence) { close = k + 1; break }
                    k += 1
                }
                guard let close else { break }
                i = close + 3
                while i < n, units[i] != 10 { i += 1 }
                continue
            }
            lineStart = u == 10 || (lineStart && (u == 32 || u == 9))
            switch u {
            case 96: // inline code: a run of backticks to the same run
                var run = 0
                while i + run < n, units[i + run] == 96 { run += 1 }
                let fence = String(repeating: "`", count: run)
                if let close = find(fence, from: i + run) { i = close + run } else { i += run }
                continue
            case 92: // backslash
                if at(i, "\\[") || at(i, "\\(") {
                    let display = units[i + 1] == 91
                    let closer = display ? "\\]" : "\\)"
                    if let close = find(closer, from: i + 2) {
                        regions.append(MathRegion(range: (i + 2)..<close, mode: display ? .display : .inline))
                        i = close + 2
                        continue
                    }
                } else if at(i, "\\begin{") {
                    var j = i + 7
                    while j < n, units[j] != 125 { j += 1 }
                    let name = String(decoding: units[(i + 7)..<min(j, n)], as: UTF16.self)
                    if environments.contains(name), let close = find("\\end{\(name)}", from: j) {
                        let end = close + "\\end{\(name)}".utf16.count
                        regions.append(MathRegion(range: i..<end, mode: .display))
                        i = end
                        continue
                    }
                }
                i += 2
                continue
            case 36: // $
                if at(i, "$$") {
                    if let close = find("$$", from: i + 2) {
                        regions.append(MathRegion(range: (i + 2)..<close, mode: .display))
                        i = close + 2
                        continue
                    }
                    i += 2
                    continue
                }
                let next = i + 1 < n ? units[i + 1] : 32
                if next != 32, next != 9, next != 10, let close = find("$", from: i + 1, stopAtBlankLine: true),
                   close > i + 1, units[close - 1] != 32 {
                    // "$5 and $10": a closing $ followed by a digit is a price.
                    let after = close + 1 < n ? units[close + 1] : 32
                    if !(after >= 48 && after <= 57) {
                        regions.append(MathRegion(range: (i + 1)..<close, mode: .inline))
                        i = close + 1
                        continue
                    }
                }
                i += 1
                continue
            default:
                i += 1
            }
        }
        return regions
    }
}
