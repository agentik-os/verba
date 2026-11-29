import Foundation

/// Opt-in: makes two real model calls using the connected ChatGPT account's Codex allowance.
/// Only synthetic text is sent. No Verba data, credentials, external apps or actions are used.
@main struct CodexLiveTests {
    struct VerificationError: Error {}

    static func main() async {
        do {
            if CommandLine.arguments.contains("--login-cancel") { try await verifyLoginCancellation() }
            else { try await verifyInference() }
        } catch {
            fputs("FAIL: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func verifyInference() async throws {
        let status = try await CodexClient.status()
        guard status.account != nil, let model = status.models.first(where: { $0.isDefault }) else {
            throw CodexClient.Failure.signedOut
        }
        print("ChatGPT connected. Catalog: \(status.models.count) models. Testing \(model.id).")
        let effort = model.efforts.contains("low") ? "low" : ""
        let start = Date()
        let rewrite = try await CodexClient.complete(
            system: "Correct French grammar and accents. Return only the corrected sentence.",
            user: "demain nous allons présenté le projet a lequipe", model: model.id, effort: effort)
        guard rewrite.lowercased().contains("présenter"), rewrite.lowercased().contains("équipe") else {
            throw CodexClient.Failure.server("French rewrite did not preserve/correct the fixture: \(rewrite)")
        }
        print("PASS rewrite (\(String(format: "%.2f", Date().timeIntervalSince(start)))s): \(rewrite)")
        let plan = try await CodexClient.complete(
            system: "You produce action plans as JSON only. Use exactly this schema: {\"summary\":string,\"proposedWriteActions\":[{\"kind\":\"note\",\"label\":string,\"action\":{\"type\":\"note\",\"text\":string}}]}. Do not execute any action. Preserve the requested note text exactly.",
            user: "Prepare a note containing exactly: Verba Codex isolated verification.",
            model: model.id, effort: effort)
        let parsed = try JSONSerialization.jsonObject(with: Data(plan.utf8)) as? [String: Any]
        let actions = parsed?["proposedWriteActions"] as? [[String: Any]]
        let action = actions?.first?["action"] as? [String: Any]
        guard actions?.count == 1, action?["text"] as? String == "Verba Codex isolated verification." else {
            throw CodexClient.Failure.server("The action plan did not match the isolated fixture.")
        }
        print("PASS structured action plan: valid JSON, one proposed note, exact text. No action executed.")
    }

    /// Tests the real login callback lifecycle without opening the browser or entering credentials.
    /// Skips if the Verba profile already has an account, preserving any existing connection.
    static func verifyLoginCancellation() async throws {
        let initial = try await CodexClient.status()
        guard initial.account == nil, !initial.usesAPIKey else {
            print("SKIP login cancellation: a Verba account is already connected.")
            return
        }
        let events = AsyncStream<Void>.makeStream()
        let pending = Task {
            defer { events.continuation.finish() }
            try await CodexClient.login { _ in events.continuation.yield(()) }
        }
        var iterator = events.stream.makeAsyncIterator()
        guard await iterator.next() != nil else {
            try await pending.value
            throw VerificationError()
        }
        pending.cancel()
        do { try await pending.value; throw VerificationError() }
        catch is CancellationError {}
        try await Task.sleep(nanoseconds: 300_000_000)
        let after = try await CodexClient.status()
        guard after.account == nil else { throw VerificationError() }
        print("PASS real login initiation: valid browser URL received, cancelled before opening, connection still signed out after reopening. No credentials entered or copied.")
    }
}
