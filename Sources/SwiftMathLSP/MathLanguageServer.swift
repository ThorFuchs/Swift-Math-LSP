import Foundation
public import LanguageServerProtocol
public import SwiftLSP
public import SwiftMathLanguageService
import Synchronization

/// A KaTeX language server: diagnostics from SwiftMath's parser, and
/// completion, signature help, hover, semantic tokens, matching delimiters
/// and folding from KaTeX 0.19.1's tables.
///
/// It understands documents of two kinds (``MathDocumentKind``): a file that
/// is one formula, such as `.katex`, and Markdown or LaTeX with formulas
/// between KaTeX's delimiters.
///
/// Run it over standard input and output with `katex-language-server`, or
/// in-process with ``MathLanguageServer/inProcess(options:)``.
public final class MathLanguageServer: LanguageServerHandler {
    /// The name and version the server reports in `initialize`.
    public static let name = "katex-language-server"
    /// The server's version.
    public static let version = "0.1.1"

    /// The semantic token types, in the order of the legend.
    public static let tokenTypes = ["function", "enumMember", "operator", "keyword", "macro", "class",
                                    "parameter", "number", "variable", "string", "comment"]

    struct Document {
        var text: String
        var version: Int
        var kind: MathDocumentKind
        var markup: MathMarkup
        var lines: TextLineIndex
        var regions: [MathRegion]
        /// The text's UTF-16 code units, kept so that each formula's source
        /// is a slice instead of a copy of the whole document.
        var units: [UInt16]

        init(text: String, version: Int, kind: MathDocumentKind, markup: MathMarkup = .markdown) {
            self.text = text
            self.version = version
            self.kind = kind
            self.markup = markup
            lines = TextLineIndex(text)
            regions = MathRegions.find(in: text, kind: kind, markup: markup)
            units = Array(text.utf16)
        }

        mutating func replace(_ text: String) {
            self.text = text
            lines = TextLineIndex(text)
            regions = MathRegions.find(in: text, kind: kind, markup: markup)
            units = Array(text.utf16)
        }

        func region(containing offset: Int) -> MathRegion? {
            regions.first { $0.range.lowerBound <= offset && offset <= $0.range.upperBound }
        }

        func source(of region: MathRegion) -> String {
            String(decoding: units[region.range], as: UTF16.self)
        }

        func key(of region: MathRegion) -> FormulaKey {
            FormulaKey(units: Array(units[region.range]), mode: region.mode)
        }
    }

    /// A formula's source and style, the key of the diagnostics cache.
    ///
    /// The source is compared by its UTF-16 code units. As a `String`, "é" as
    /// one scalar would equal "e" with a combining accent, and one spelling
    /// would get the other's problems, whose ranges don't fit it.
    struct FormulaKey: Hashable {
        var units: [UInt16]
        var mode: MathMode
    }

    struct State {
        var documents: [DocumentURI: Document] = [:]
        var service: MathLanguageService
        /// The problems of each formula last checked, so that an edit checks
        /// only the formulas it changed.
        var problems: [FormulaKey: [MathLanguageService.Problem]] = [:]
        var snippets = false
        /// The options the server was created with, before the client's macros.
        var baseOptions: RenderOptions
        /// The client's code action capabilities, for the shape of the answer.
        var codeActionCapabilities: TextDocumentClientCapabilities.CodeAction?
        var markdown = true
    }

    let state: Mutex<State>

    /// A server.
    ///
    /// - Parameter options: KaTeX render options for diagnostics, such as
    ///   macros. A client can add macros with the `macros` member of its
    ///   initialization options.
    public init(options: RenderOptions = .init()) {
        state = Mutex(State(service: MathLanguageService(options: options), baseOptions: options))
    }

    // MARK: LanguageServerHandler

    public func handle(_ request: any _RequestType, connection: LanguageClientConnection) async -> LSPResult<any ResponseType> {
        switch request {
        case let initialize as InitializeRequest: return .success(self.initialize(initialize))
        case is ShutdownRequest: return .success(VoidResponse())
        case let completion as CompletionRequest: return .success(self.completion(completion))
        case let hover as HoverRequest: return .success(self.hover(hover))
        case let signature as SignatureHelpRequest: return .success(self.signatureHelp(signature))
        case let tokens as DocumentSemanticTokensRequest: return .success(self.semanticTokens(tokens))
        case let highlight as DocumentHighlightRequest: return .success(self.highlights(highlight))
        case let folding as FoldingRangeRequest: return .success(self.foldingRanges(folding))
        case let actions as CodeActionRequest: return .success(self.codeActions(actions))
        case let symbols as DocumentSymbolRequest: return .success(self.documentSymbols(symbols))
        default: return .failure(.methodNotFound(type(of: request).method))
        }
    }

    public func handle(_ notification: any NotificationType, connection: LanguageClientConnection) async {
        let changed: DocumentURI?
        switch notification {
        case let open as DidOpenTextDocumentNotification:
            let item = open.textDocument
            let kind = MathDocumentKind(languageID: item.language.rawValue, uri: item.uri.stringValue)
            let markup = MathMarkup(languageID: item.language.rawValue, uri: item.uri.stringValue)
            state.withLock { $0.documents[item.uri] = Document(text: item.text, version: item.version, kind: kind, markup: markup) }
            changed = item.uri
        case let change as DidChangeTextDocumentNotification:
            state.withLock { state in
                guard var document = state.documents[change.textDocument.uri] else { return }
                var text = document.text
                for event in change.contentChanges {
                    if let range = event.range {
                        let lines = TextLineIndex(text)
                        text = (text as NSString).replacingCharacters(in: lines.range(of: range), with: event.text)
                    } else {
                        text = event.text
                    }
                }
                document.replace(text)
                document.version = change.textDocument.version
                state.documents[change.textDocument.uri] = document
            }
            changed = change.textDocument.uri
        case let configuration as DidChangeConfigurationNotification:
            for published in changeConfiguration(configuration) { try? await connection.send(published) }
            changed = nil
        case let close as DidCloseTextDocumentNotification:
            state.withLock { _ = $0.documents.removeValue(forKey: close.textDocument.uri) }
            try? await connection.send(PublishDiagnosticsNotification(uri: close.textDocument.uri, diagnostics: []))
            changed = nil
        default:
            changed = nil
        }
        if let changed, let published = diagnostics(for: changed) {
            try? await connection.send(published)
        }
    }

    // MARK: Requests

    func initialize(_ request: InitializeRequest) -> ServerInitializeResult {
        let snippets = request.capabilities.textDocument?.completion?.completionItem?.snippetSupport ?? false
        let macros = Self.macros(from: request.initializationOptions)
        let codeAction = request.capabilities.textDocument?.codeAction
        state.withLock { state in
            state.snippets = snippets
            state.codeActionCapabilities = codeAction
            if !macros.isEmpty {
                var options = state.service.options
                options.macros.merge(macros) { _, new in new }
                state.service = MathLanguageService(options: options)
                state.problems = [:]
            }
        }
        return ServerInitializeResult(capabilities: ServerCapabilities(
            positionEncoding: .utf16,
            textDocumentSync: .options(TextDocumentSyncOptions(openClose: true, change: .incremental, willSave: false)),
            hoverProvider: .bool(true),
            completionProvider: CompletionOptions(resolveProvider: false, triggerCharacters: ["\\", "{"]),
            signatureHelpProvider: SignatureHelpOptions(triggerCharacters: ["{", "["], retriggerCharacters: ["}", "]"]),
            documentHighlightProvider: .bool(true),
            documentSymbolProvider: .bool(true),
            codeActionProvider: .value(.supportsCodeActionRequestsWithLiterals(CodeActionOptions(codeActionKinds: [.quickFix]))),
            foldingRangeProvider: .bool(true),
            semanticTokensProvider: SemanticTokensOptions(
                legend: SemanticTokensLegend(tokenTypes: Self.tokenTypes, tokenModifiers: []),
                full: .bool(true))
        ), serverInfo: .init(name: Self.name, version: Self.version))
    }

    /// Macros from `initializationOptions: {"macros": {"\\RR": "\\mathbb{R}"}}`.
    static func macros(from options: LSPAny?) -> [String: String] {
        guard case .dictionary(let members)? = options, case .dictionary(let macros)? = members["macros"] else { return [:] }
        var out: [String: String] = [:]
        for (name, value) in macros { if case .string(let body) = value { out[name] = body } }
        return out
    }

    /// The diagnostics of every formula of a document. Formulas whose
    /// source and style are unchanged since the last check reuse its result.
    func diagnostics(for uri: DocumentURI) -> PublishDiagnosticsNotification? {
        state.withLock { state in
            guard let document = state.documents[uri] else { return nil }
            var diagnostics: [LanguageServerProtocol.Diagnostic] = []
            for region in document.regions {
                let key = document.key(of: region)
                let problems: [MathLanguageService.Problem]
                if let cached = state.problems[key] {
                    problems = cached
                } else {
                    var service = state.service
                    service.mode = region.mode
                    problems = service.diagnostics(in: document.source(of: region))
                    state.problems[key] = problems
                }
                for problem in problems {
                    let range = shifted(problem.range, by: region)
                    let severity: DiagnosticSeverity = switch problem.severity {
                    case .error: .error
                    case .warning: .warning
                    case .information: .information
                    }
                    diagnostics.append(LanguageServerProtocol.Diagnostic(
                        range: document.lines.position(of: range.lowerBound)..<document.lines.position(of: range.upperBound),
                        severity: severity, code: problem.code.map { .string($0) }, source: "katex", message: problem.message))
                }
            }
            Self.trimCache(&state)
            return PublishDiagnosticsNotification(uri: uri, version: document.version, diagnostics: diagnostics)
        }
    }

    /// Keeps the cache to the formulas of the open documents once it grows
    /// well past them, so that edits don't accumulate stale entries.
    private static func trimCache(_ state: inout State) {
        let formulas = state.documents.values.reduce(0) { $0 + $1.regions.count }
        guard state.problems.count > 2 * formulas + 1_000 else { return }
        var live: Set<FormulaKey> = []
        for document in state.documents.values {
            for region in document.regions { live.insert(document.key(of: region)) }
        }
        state.problems = state.problems.filter { live.contains($0.key) }
    }

    private func shifted(_ range: Range<Int>, by region: MathRegion) -> Range<Int> {
        (range.lowerBound + region.range.lowerBound)..<(range.upperBound + region.range.lowerBound)
    }

    /// The document, its region at a position, the region's source, and the
    /// offset in that source.
    private func locate(_ uri: DocumentURI, _ position: Position)
        -> (Document, MathRegion, String, Int, MathLanguageService, Bool)? {
        state.withLock { state in
            guard let document = state.documents[uri] else { return nil }
            let offset = document.lines.offset(of: position)
            guard let region = document.region(containing: offset) else { return nil }
            var service = state.service
            service.mode = region.mode
            return (document, region, document.source(of: region), offset - region.range.lowerBound, service, state.snippets)
        }
    }

    func completion(_ request: CompletionRequest) -> CompletionList {
        guard let (document, region, source, offset, service, snippets) = locate(request.textDocument.uri, request.position),
              let completion = service.completions(in: source, at: offset) else {
            return CompletionList(isIncomplete: false, items: [])
        }
        let range = shifted(completion.range, by: region)
        let lspRange = document.lines.position(of: range.lowerBound)..<document.lines.position(of: range.upperBound)
        let items = completion.suggestions.enumerated().map { index, suggestion -> CompletionItem in
            let kind: CompletionItemKind = switch (suggestion.kind, suggestion.command?.kind) {
            case (.environment, _): .module
            case (_, .symbol?): .constant
            case (_, .macro?): .snippet
            default: .function
            }
            let documentation = suggestion.command.map { StringOrMarkupContent.markupContent(MarkupContent(kind: .markdown, value: Self.markdown($0))) }
            let text = snippets ? suggestion.snippet : suggestion.insertText
            return CompletionItem(
                label: suggestion.label, kind: kind, detail: suggestion.detail.isEmpty ? nil : suggestion.detail,
                documentation: documentation,
                sortText: String(format: "%05d", index),
                filterText: suggestion.label,
                insertTextFormat: snippets ? .snippet : .plain,
                textEdit: .textEdit(TextEdit(range: lspRange, newText: text)))
        }
        return CompletionList(isIncomplete: false, items: items)
    }

    static func markdown(_ command: MathLanguageService.Command) -> String {
        MathLanguageService().hover(in: command.name, at: 1)?.markdown ?? command.name
    }

    func hover(_ request: HoverRequest) -> HoverResponse? {
        guard let (document, region, source, offset, service, _) = locate(request.textDocument.uri, request.position),
              let hover = service.hover(in: source, at: offset) else { return nil }
        let range = shifted(hover.range, by: region)
        return HoverResponse(contents: .markupContent(MarkupContent(kind: .markdown, value: hover.markdown)),
                             range: document.lines.position(of: range.lowerBound)..<document.lines.position(of: range.upperBound))
    }

    func signatureHelp(_ request: SignatureHelpRequest) -> SignatureHelp? {
        guard let (_, _, source, offset, service, _) = locate(request.textDocument.uri, request.position),
              let help = service.signatureHelp(in: source, at: offset) else { return nil }
        let parameters = help.parameters.map { ParameterInformation(label: .offsets(start: $0.lowerBound, end: $0.upperBound)) }
        let documentation = StringOrMarkupContent.markupContent(MarkupContent(kind: .markdown, value: Self.markdown(help.command)))
        return SignatureHelp(signatures: [SignatureInformation(label: help.label, documentation: documentation, parameters: parameters)],
                             activeSignature: 0, activeParameter: help.activeParameter)
    }

    func semanticTokens(_ request: DocumentSemanticTokensRequest) -> DocumentSemanticTokensResponse? {
        state.withLock { state in
            guard let document = state.documents[request.textDocument.uri] else { return nil }
            var data: [UInt32] = []
            var previous = Position(line: 0, utf16index: 0)
            for region in document.regions {
                for token in state.service.tokens(in: document.source(of: region)) {
                    guard let type = Self.tokenType(token.kind) else { continue }
                    let range = shifted(token.range, by: region)
                    // Tokens may not span lines: emit one piece per line.
                    let first = document.lines.position(of: range.lowerBound)
                    let last = document.lines.position(of: range.upperBound)
                    for line in first.line...last.line {
                        let lineStart = line == first.line ? first.utf16index : 0
                        let lineEnd = line == last.line ? last.utf16index
                            : document.lines.offset(of: Position(line: line + 1, utf16index: 0))
                                - document.lines.offset(of: Position(line: line, utf16index: 0)) - 1
                        let length = lineEnd - lineStart
                        guard length > 0 else { continue }
                        let position = Position(line: line, utf16index: lineStart)
                        let deltaLine = position.line - previous.line
                        let deltaStart = deltaLine == 0 ? position.utf16index - previous.utf16index : position.utf16index
                        data += [UInt32(deltaLine), UInt32(deltaStart), UInt32(length), UInt32(type), 0]
                        previous = position
                    }
                }
            }
            return DocumentSemanticTokensResponse(data: data)
        }
    }

    static func tokenType(_ kind: MathLanguageService.Token.Kind) -> Int? {
        let name: String? = switch kind {
        case .function: "function"
        case .symbol: "enumMember"
        case .operator, .largeOperator, .script: "operator"
        case .delimiter, .alignment: "keyword"
        case .unknown: "macro"
        case .environment: "class"
        case .parameter: "parameter"
        case .number: "number"
        case .variable: "variable"
        case .text: "string"
        case .comment: "comment"
        case .bracket: nil
        }
        return name.flatMap { tokenTypes.firstIndex(of: $0) }
    }

    func highlights(_ request: DocumentHighlightRequest) -> [DocumentHighlight]? {
        guard let (document, region, source, offset, service, _) = locate(request.textDocument.uri, request.position) else { return nil }
        let touches = { (range: Range<Int>) in range.contains(offset) || range.upperBound == offset }
        let pairs = service.delimiterPairs(in: source).filter { touches($0.open) || touches($0.close) }
        guard let pair = pairs.min(by: { $0.open.count + $0.close.count < $1.open.count + $1.close.count }) else { return [] }
        return [pair.open, pair.close].map { range in
            let shiftedRange = shifted(range, by: region)
            return DocumentHighlight(range: document.lines.position(of: shiftedRange.lowerBound)..<document.lines.position(of: shiftedRange.upperBound),
                                     kind: .text)
        }
    }

    func foldingRanges(_ request: FoldingRangeRequest) -> [FoldingRange]? {
        state.withLock { state in
            guard let document = state.documents[request.textDocument.uri] else { return nil }
            var ranges: [FoldingRange] = []
            for region in document.regions {
                let start = document.lines.position(of: region.range.lowerBound).line
                let end = document.lines.position(of: region.range.upperBound).line
                if document.kind == .delimited, end > start { ranges.append(FoldingRange(startLine: start, endLine: end)) }
                for environment in state.service.environments(in: document.source(of: region)) where environment.isClosed {
                    let range = shifted(environment.range, by: region)
                    let first = document.lines.position(of: range.lowerBound).line
                    let last = document.lines.position(of: range.upperBound).line
                    if last > first { ranges.append(FoldingRange(startLine: first, endLine: last, collapsedText: environment.name)) }
                }
            }
            return ranges
        }
    }
}

/// `InitializeResult` with the server's name and version, which the
/// protocol model leaves out.
struct ServerInitializeResult: ResponseType, Hashable {
    struct ServerInfo: Codable, Hashable, Sendable {
        var name: String
        var version: String
    }
    var capabilities: ServerCapabilities
    var serverInfo: ServerInfo
}
