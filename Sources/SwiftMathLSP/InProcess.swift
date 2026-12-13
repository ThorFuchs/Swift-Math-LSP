public import SwiftLSP
public import SwiftMathLanguageService

extension MathLanguageServer {
    /// A server running in this process, and a client connected to it.
    ///
    /// The two talk over an ``InMemoryTransport`` pair, so an editor built on
    /// ``LanguageServerConnection`` (such as `SwiftLSPEditor`) uses the same
    /// server on iOS, where a separate server process isn't possible.
    ///
    /// The client is started; initialize it before sending requests. The
    /// server runs until the client sends `exit` or closes, whether or not
    /// you keep the server's connection.
    ///
    /// - Parameter options: KaTeX render options for diagnostics.
    /// - Returns: The client, and the server's connection.
    public static func inProcess(options: RenderOptions = .init()) async throws
        -> (client: LanguageServerConnection, server: LanguageClientConnection) {
        let (clientEnd, serverEnd) = InMemoryTransport.pair()
        let server = LanguageClientConnection(transport: serverEnd, handler: MathLanguageServer(options: options))
        try await server.start()
        // The connection's own tasks hold it weakly: keep it until it closes,
        // so a caller may drop the server and keep only the client.
        Task { await server.waitUntilClosed() }
        let client = LanguageServerConnection(transport: clientEnd)
        try await client.start()
        return (client, server)
    }
}
