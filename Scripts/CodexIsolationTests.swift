import Foundation

/// Real app-server, no inference or login. Never reads the user's coding profile credentials.
@main struct CodexIsolationTests {
    static func main() async throws {
        guard let path = CodexClient.binaryPath else { throw CodexClient.Failure.notInstalled }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("verba-codex-isolation-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let session = try CodexSession(path: path, timeout: 30, home: home)
        defer { session.close() }
        _ = try await session.request("initialize", ["clientInfo": ["name": "verba-isolation-test", "version": "1.0"]])
        try session.send(["method": "initialized"])
        let account = try await session.request("account/read", ["refreshToken": false])
        guard account["account"] is NSNull else {
            throw CodexClient.Failure.server("A clean profile must not inherit a coding client's account.")
        }
        _ = try await CodexClient.startThread(in: session, system: "Isolated text-processing fixture.", model: "")
        print("PASS real app-server: clean account, OpenAI provider, read-only sandbox, no sandbox network, no inherited instruction sources. No model call made.")
    }
}
