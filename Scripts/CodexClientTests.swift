import Foundation

@main struct CodexClientTests {
    struct VerificationError: Error { let message: String }
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw VerificationError(message: message) }
    }

    static func main() async throws {
        setbuf(stdout, nil)
        let path = CommandLine.arguments[1]
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("verba-codex-test-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        for scenario in ["normal", "stderr"] {
            let session = try CodexSession(path: path, timeout: 3,
                environment: ["PATH": "/usr/bin:/bin", "VERBA_CODEX_TEST": scenario,
                              "OPENAI_API_KEY": "isolated-fake-key", "CODEX_API_KEY": "isolated-fake-key",
                              "CODEX_HOME": "/never-use-inherited-home", "CODEX_SQLITE_HOME": "/never-use-inherited-state"], home: home)
            let result = try await session.request("probe", [:])
            try check(result["text"] as? String == "Équipe prête", "fragmented UTF-8 RPC reply")
            try check(result["secretRemoved"] as? Bool == true, "API key environment must be removed")
            try check(result["home"] as? String == home.path, "Codex profile must be isolated")
            let event = try await session.nextEvent()
            try check(event?["method"] as? String == "turn/completed", "early notification must not be lost")
            session.close()
            print("PASS \(scenario): fragmented JSON, early events, API isolation")
        }
        for scenario in ["hang", "permission", "malformed", "cancel"] {
            let session = try CodexSession(path: path, timeout: scenario == "hang" ? 0.2 : 3,
                environment: ["PATH": "/usr/bin:/bin", "VERBA_CODEX_TEST": scenario == "cancel" ? "hang" : scenario], home: home)
            let start = Date()
            let task = Task {
                try await withTaskCancellationHandler {
                    try await session.request("probe", [:])
                } onCancel: { session.close(error: CancellationError()) }
            }
            if scenario == "cancel" {
                try await Task.sleep(nanoseconds: 100_000_000)
                task.cancel()
            }
            do {
                _ = try await task.value
                throw VerificationError(message: "\(scenario) must fail")
            } catch {
                switch (scenario, error) {
                case ("hang", CodexClient.Failure.timedOut),
                     ("permission", CodexClient.Failure.toolAttempt),
                     ("malformed", CodexClient.Failure.server),
                     ("cancel", is CancellationError): break
                default: throw error
                }
            }
            session.close()
            try check(Date().timeIntervalSince(start) < 2, "\(scenario) must unblock promptly")
            try await Task.sleep(nanoseconds: 200_000_000)
            try check(!FileManager.default.fileExists(atPath: session.directory.path), "\(scenario) cleanup")
            print("PASS \(scenario): failure surfaced, child stopped, temporary directory removed")
        }
        for scenario in ["completion", "completion-fast-image", "completion-empty", "completion-quota", "completion-signed-out", "completion-api-key", "completion-unsafe", "completion-instructions", "completion-network"] {
            let session = try CodexSession(path: path, timeout: 3,
                environment: ["PATH": "/usr/bin:/bin", "VERBA_CODEX_TEST": scenario], home: home)
            defer { session.close() }
            do {
                let text = try await CodexClient.complete(in: session, system: "Plan the action", user: "fixture", model: "fixture", effort: "medium",
                    fast: scenario == "completion-fast-image", imagePNG: scenario == "completion-fast-image" ? Data([1, 2, 3]) : nil)
                try check(["completion", "completion-fast-image"].contains(scenario), "\(scenario) must fail")
                let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
                try check(json?["summary"] as? String == "Ready", "final JSON excludes commentary")
            } catch {
                switch (scenario, error) {
                case ("completion-empty", CodexClient.Failure.empty),
                     ("completion-quota", CodexClient.Failure.server("Usage limit reached")),
                     ("completion-signed-out", CodexClient.Failure.signedOut),
                     ("completion-api-key", CodexClient.Failure.apiKeyAccount),
                     ("completion-unsafe", CodexClient.Failure.server),
                     ("completion-instructions", CodexClient.Failure.server),
                     ("completion-network", CodexClient.Failure.server): break
                default: throw error
                }
            }
            print("PASS \(scenario): completion contract and account boundaries")
        }
    }
}
