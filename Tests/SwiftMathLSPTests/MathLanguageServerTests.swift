import Foundation
import LanguageServerProtocol
import SwiftLSP
import Testing
@testable import SwiftMathLSP

@Suite struct MathRegionsTests {
    private func sources(_ text: String, _ kind: MathDocumentKind = .delimited) -> [String] {
        let utf16 = Array(text.utf16)
        return MathRegions.find(in: text, kind: kind).map { String(decoding: utf16[$0.range], as: UTF16.self) }
    }

    @Test func formulaFilesAreOneRegion() {
        let regions = MathRegions.find(in: "x^2 + $y$", kind: .formula)
        #expect(regions.count == 1)
        #expect(regions[0].range == 0..<9)
        #expect(regions[0].mode == .display)
    }

    @Test func findsKaTeXDelimiters() {
        #expect(sources("a $x$ b $$y$$ c \\(z\\) d \\[w\\]") == ["x", "y", "z", "w"])
    }

    @Test func skipsCodeAndPrices() {
        #expect(sources("`$x$` and costs $5 and $10 today") == [])
        #expect(sources("```\n$x$\n```\n$y$") == ["y"])
    }

    @Test func environmentsAreWholeRegions() {
        #expect(sources("Text\n\\begin{align}a&=b\\end{align}") == ["\\begin{align}a&=b\\end{align}"])
    }

    @Test func documentKindFollowsLanguageAndExtension() {
        #expect(MathDocumentKind(languageID: "katex", uri: "file:///a.txt") == .formula)
        #expect(MathDocumentKind(languageID: "plaintext", uri: "file:///a.katex") == .formula)
        #expect(MathDocumentKind(languageID: "markdown", uri: "file:///a.md") == .delimited)
    }
}

@Suite struct MathLanguageServerTests {
    private let markdown = try! DocumentURI(string: "file:///notes.md")
    private let formula = try! DocumentURI(string: "file:///f.katex")

    private func start(snippets: Bool = false, macros: [String: String] = [:]) async throws
        -> (LanguageServerConnection, AsyncStream<ServerNotification>) {
        let (client, _) = try await MathLanguageServer.inProcess()
        let notifications = await client.notifications()
        var capabilities = ClientCapabilities()
        if snippets {
            capabilities.textDocument = TextDocumentClientCapabilities(completion: .init(completionItem: .init(snippetSupport: true)))
        }
        let options: LSPAny? = macros.isEmpty ? nil
            : .dictionary(["macros": .dictionary(macros.mapValues { .string($0) })])
        let result = try await client.initialize(InitializeRequest(
            rootURI: nil, initializationOptions: options, capabilities: capabilities, workspaceFolders: nil))
        #expect(result.capabilities.completionProvider?.triggerCharacters == ["\\", "{"])
        return (client, notifications)
    }

    private func open(_ client: LanguageServerConnection, _ uri: DocumentURI, _ text: String, language: Language = .markdown) async throws {
        try await client.send(DidOpenTextDocumentNotification(textDocument: TextDocumentItem(
            uri: uri, language: language, version: 1, text: text)))
    }

    private func nextDiagnostics(_ notifications: AsyncStream<ServerNotification>) async -> PublishDiagnosticsNotification? {
        for await notification in notifications {
            if case .known(let published as PublishDiagnosticsNotification) = notification { return published }
        }
        return nil
    }

    @Test func publishesDiagnosticsAtTheFormula() async throws {
        let (client, notifications) = try await start()
        try await open(client, markdown, "# Notes\n\nSee $\\frac{a}{$ here.")
        let published = try #require(await nextDiagnostics(notifications))
        let diagnostic = try #require(published.diagnostics.first)
        #expect(diagnostic.severity == .error)
        #expect(diagnostic.source == "katex")
        #expect(diagnostic.range.lowerBound.line == 2)
        #expect(diagnostic.range.lowerBound.utf16index >= 5)
        await client.close()
    }

    @Test func cleanFormulasHaveNoDiagnosticsAndChangesRepublish() async throws {
        let (client, notifications) = try await start()
        try await open(client, formula, "\\frac{a}{b}", language: Language(rawValue: "katex"))
        #expect(try #require(await nextDiagnostics(notifications)).diagnostics.isEmpty)

        // Break the formula with an incremental change.
        try await client.send(DidChangeTextDocumentNotification(
            textDocument: VersionedTextDocumentIdentifier(formula, version: 2),
            contentChanges: [TextDocumentContentChangeEvent(
                range: Position(line: 0, utf16index: 10)..<Position(line: 0, utf16index: 11), text: "")]))
        let changed = try #require(await nextDiagnostics(notifications))
        #expect(changed.version == 2)
        #expect(!changed.diagnostics.isEmpty)
        await client.close()
    }

    @Test func macrosFromInitializationOptions() async throws {
        let (client, notifications) = try await start(macros: ["\\RR": "\\mathbb{R}"])
        try await open(client, formula, "x \\in \\RR", language: Language(rawValue: "katex"))
        #expect(try #require(await nextDiagnostics(notifications)).diagnostics.isEmpty)
        await client.close()
    }

    @Test func completesCommands() async throws {
        let (client, _) = try await start(snippets: true)
        try await open(client, markdown, "Area $\\fr$")
        let list = try await client.send(CompletionRequest(
            textDocument: TextDocumentIdentifier(markdown), position: Position(line: 0, utf16index: 9)))
        let frac = try #require(list.items.first { $0.label == "\\frac" })
        #expect(frac.insertTextFormat == .snippet)
        guard case .textEdit(let edit)? = frac.textEdit else { Issue.record("no edit"); return }
        #expect(edit.newText == "\\\\frac{$1}{$2}$0" || edit.newText == "\\frac{$1}{$2}$0")
        #expect(edit.range == Position(line: 0, utf16index: 6)..<Position(line: 0, utf16index: 9))

        // Outside math there is nothing to complete.
        let outside = try await client.send(CompletionRequest(
            textDocument: TextDocumentIdentifier(markdown), position: Position(line: 0, utf16index: 2)))
        #expect(outside.items.isEmpty)
        await client.close()
    }

    @Test func hoverAndSignatureHelp() async throws {
        let (client, _) = try await start()
        try await open(client, formula, "\\sqrt[3]{x}", language: Language(rawValue: "katex"))
        let hover = try await client.send(HoverRequest(
            textDocument: TextDocumentIdentifier(formula), position: Position(line: 0, utf16index: 2)))
        guard case .markupContent(let content)? = hover?.contents else { Issue.record("no hover"); return }
        #expect(content.value.contains("\\sqrt"))

        let help = try #require(try await client.send(SignatureHelpRequest(
            textDocument: TextDocumentIdentifier(formula), position: Position(line: 0, utf16index: 9))))
        #expect(help.signatures.first?.label == "\\sqrt[#1]{#2}")
        #expect(help.activeParameter == 1)
        await client.close()
    }

    @Test func semanticTokensHighlightsAndFolding() async throws {
        let (client, _) = try await start()
        let text = "$$\n\\begin{aligned}\n\\alpha &= {x}\n\\end{aligned}\n$$"
        try await open(client, markdown, text)
        let tokens = try #require(try await client.send(DocumentSemanticTokensRequest(textDocument: TextDocumentIdentifier(markdown))))
        #expect(tokens.data.count % 5 == 0)
        #expect(!tokens.data.isEmpty)
        // No token spans a line: every token ends within its line.
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.utf16.count }
        var line = 0, column = 0
        for index in stride(from: 0, to: tokens.data.count, by: 5) {
            line += Int(tokens.data[index])
            column = tokens.data[index] == 0 ? column + Int(tokens.data[index + 1]) : Int(tokens.data[index + 1])
            #expect(column + Int(tokens.data[index + 2]) <= lines[line])
        }

        let highlights = try #require(try await client.send(DocumentHighlightRequest(
            textDocument: TextDocumentIdentifier(markdown), position: Position(line: 2, utf16index: 10))))
        #expect(highlights.map(\.range.lowerBound) == [Position(line: 2, utf16index: 10), Position(line: 2, utf16index: 12)])

        let folds = try #require(try await client.send(FoldingRangeRequest(textDocument: TextDocumentIdentifier(markdown))))
        #expect(folds.contains { $0.startLine == 0 && $0.endLine == 4 })
        #expect(folds.contains { $0.startLine == 1 && $0.endLine == 3 })
        await client.close()
    }

    @Test func shutsDownCleanly() async throws {
        let (client, server) = try await MathLanguageServer.inProcess()
        _ = try await client.initialize(InitializeRequest(rootURI: nil, capabilities: ClientCapabilities(), workspaceFolders: nil))
        try await client.shutdown()
        await server.waitUntilClosed()
        #expect(await server.state == .closed)
    }
}

