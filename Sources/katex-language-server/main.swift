import Foundation
import SwiftLSP
import SwiftMathLSP

// katex-language-server: a KaTeX language server over standard input and output.
if CommandLine.arguments.contains("--version") {
    print("\(MathLanguageServer.name) \(MathLanguageServer.version)")
    exit(0)
}
if CommandLine.arguments.contains("--help") || CommandLine.arguments.contains("-h") {
    print("""
    usage: katex-language-server [--stdio]

    A language server for KaTeX formulas. It speaks the Language Server
    Protocol over standard input and output, for .katex files and for math
    between KaTeX's delimiters in Markdown and LaTeX.
    """)
    exit(0)
}

let connection = LanguageClientConnection(transport: FileHandleTransport.standardIO, handler: MathLanguageServer())
let clean = try await connection.run()
exit(clean ? 0 : 1)
