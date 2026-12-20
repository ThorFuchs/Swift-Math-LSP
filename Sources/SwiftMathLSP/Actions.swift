import Foundation
import LanguageServerProtocol
import SwiftLSP
import SwiftMathLanguageService

// Quick fixes, the outline of a document's formulas, and settings changes.
extension MathLanguageServer {
    // MARK: Quick fixes

    /// Quick fixes for the server's own diagnostics: the command KaTeX names
    /// in place of an unsupported one, such as `\vert` for `\arrowvert`, and
    /// close spellings of an undefined command, such as `\alpha` for `\alpah`.
    func codeActions(_ request: CodeActionRequest) -> CodeActionRequestResponse {
        let (document, macros, capabilities) = state.withLock { state in
            (state.documents[request.textDocument.uri], Array(state.service.options.macros.keys), state.codeActionCapabilities)
        }
        guard let document else { return CodeActionRequestResponse(codeActions: [], clientCapabilities: capabilities) }
        var actions: [CodeAction] = []
        for diagnostic in request.context.diagnostics where diagnostic.source == "katex" {
            let range = document.lines.offset(of: diagnostic.range.lowerBound)..<document.lines.offset(of: diagnostic.range.upperBound)
            guard range.lowerBound >= 0, range.upperBound <= document.units.count, !range.isEmpty else { continue }
            // The parser's range takes in the spaces after a control word;
            // the fix replaces the name alone.
            let name = String(decoding: document.units[range], as: UTF16.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let nameEnd = range.lowerBound + name.utf16.count
            let nameRange = diagnostic.range.lowerBound..<document.lines.position(of: nameEnd)
            for replacement in Self.replacements(for: name, message: diagnostic.message, macros: macros) {
                let edit = TextEdit(range: nameRange, newText: replacement)
                actions.append(CodeAction(title: "Change to \(replacement)", kind: .quickFix, diagnostics: [diagnostic],
                                          edit: WorkspaceEdit(changes: [request.textDocument.uri: [edit]])))
            }
        }
        return CodeActionRequestResponse(codeActions: actions, clientCapabilities: capabilities)
    }

    /// What to write instead of the command `name`, best first.
    static func replacements(for name: String, message: String, macros: [String]) -> [String] {
        guard name.hasPrefix("\\"), name.count > 1, name.dropFirst().allSatisfy(\.isLetter) else { return [] }
        if let command = MathLanguageService.command(named: name), command.kind == .unsupported {
            // KaTeX's support table: "Not supported: see \vert".
            if let note = command.note, let range = note.range(of: "see \\") {
                let target = String(note[note.index(before: range.upperBound)...])
                let word = target.prefix { $0 == "\\" || $0.isLetter }
                // \raise takes its arguments differently from \raisebox: no
                // name swap fixes it.
                if word.count > 1, word != "\\raisebox", MathLanguageService.command(named: String(word)) != nil {
                    return [target]
                }
            }
            return []
        }
        guard message.hasPrefix("Undefined control sequence") else { return [] }
        let typed = Array(name.dropFirst().unicodeScalars)
        let limit = typed.count <= 3 ? 1 : 2
        var candidates: [(name: String, distance: Int, uses: Int)] = []
        for macro in macros where macro.hasPrefix("\\") {
            let distance = editDistance(typed, Array(macro.dropFirst().unicodeScalars), limit: limit)
            if distance <= limit { candidates.append((macro, distance, Int.max)) }
        }
        for command in MathLanguageService.commands where command.kind != .unsupported && command.name.count > 2 {
            guard command.name.dropFirst().allSatisfy(\.isLetter) else { continue }
            let distance = editDistance(typed, Array(command.name.dropFirst().unicodeScalars), limit: limit)
            if distance <= limit { candidates.append((command.name, distance, command.uses)) }
        }
        let best = candidates.sorted {
            ($0.distance, -$0.uses, $0.name) < ($1.distance, -$1.uses, $1.name)
        }.prefix(3).map(\.name)
        return Array(best)
    }

    /// The Damerau–Levenshtein distance (with adjacent swaps), or `limit + 1`
    /// as soon as it must exceed `limit`.
    static func editDistance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar], limit: Int) -> Int {
        if abs(a.count - b.count) > limit { return limit + 1 }
        var previous2 = [Int](repeating: 0, count: b.count + 1)
        var previous = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var current = [Int](repeating: 0, count: b.count + 1)
            current[0] = i
            var rowMinimum = current[0]
            for j in stride(from: 1, through: b.count, by: 1) {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    current[j] = min(current[j], previous2[j - 2] + 1)
                }
                rowMinimum = min(rowMinimum, current[j])
            }
            if rowMinimum > limit { return limit + 1 }
            previous2 = previous
            previous = current
        }
        return a.isEmpty ? b.count : previous[b.count]
    }

    // MARK: Outline

    /// The display formulas of a Markdown or LaTeX document, in order, for an
    /// editor's outline: `$$…$$`, `\[…\]` and math environments. Inline
    /// formulas would crowd it and are left out; a formula file has none.
    func documentSymbols(_ request: DocumentSymbolRequest) -> DocumentSymbolResponse {
        state.withLock { state in
            guard let document = state.documents[request.textDocument.uri], document.kind == .delimited else {
                return .documentSymbols([])
            }
            let symbols = document.regions.filter { $0.mode == .display }.compactMap { region -> DocumentSymbol? in
                let source = document.source(of: region)
                let name = Self.outlineName(source)
                guard !name.isEmpty else { return nil }
                let range = document.lines.position(of: region.range.lowerBound)..<document.lines.position(of: region.range.upperBound)
                let environment = source.hasPrefix("\\begin{") ? source.dropFirst(7).prefix { $0 != "}" } : nil
                return DocumentSymbol(name: name, detail: environment.map(String.init) ?? "display formula",
                                      kind: .operator, range: range, selectionRange: range)
            }
            return .documentSymbols(symbols)
        }
    }

    /// A formula as one line of at most 60 characters, its `\tag` first.
    static func outlineName(_ source: String) -> String {
        var text = source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let tag = text.range(of: "\\tag{"), let close = text[tag.upperBound...].firstIndex(of: "}") {
            let label = text[tag.upperBound..<close]
            text.removeSubrange(tag.lowerBound...close)
            text = "(\(label)) " + text.trimmingCharacters(in: .whitespaces)
        }
        return text.count > 60 ? String(text.prefix(59)) + "…" : text
    }

    // MARK: Settings

    /// Takes the client's macros from `workspace/didChangeConfiguration`,
    /// either `{"macros": {…}}` or `{"katex": {"macros": {…}}}`, and returns
    /// the open documents' diagnostics checked against them.
    func changeConfiguration(_ notification: DidChangeConfigurationNotification) -> [PublishDiagnosticsNotification] {
        guard case .unknown(let settings) = notification.settings else { return [] }
        var section = settings
        if case .dictionary(let members) = settings, let katex = members["katex"] { section = katex }
        guard case .dictionary(let members) = section, members["macros"] != nil else { return [] }
        let macros = Self.macros(from: section)
        let uris: [DocumentURI] = state.withLock { state in
            var options = state.baseOptions
            options.macros.merge(macros) { _, new in new }
            state.service = MathLanguageService(options: options)
            state.problems = [:]
            return Array(state.documents.keys)
        }
        return uris.compactMap { diagnostics(for: $0) }
    }
}
