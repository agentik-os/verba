import Foundation

/// Immutable user/account and engine choices for one plan, its clarifications and confirmations.
/// Provider bindings come only from the authenticated relay, never from generated JSON.
struct ActionRequestContext {
    let token: String
    let uid: String
    let revision: UUID
    let model: String
    let effort: String
    let fast: Bool
    let screenPNG: Data?
    var connectionIds: [String: String]

    @MainActor init(screenPNG: Data? = nil) throws {
        guard let token = AuthToken.current else { throw ActionAgentError.notSignedIn }
        self.token = token
        uid = Settings.shared.uid
        revision = AuthToken.revision
        model = Settings.shared.actionCodexModel
        effort = Settings.shared.actionCodexEffort
        fast = Settings.shared.actionCodexFast
        self.screenPNG = screenPNG
        connectionIds = ComposioStore.shared.selectedConnectionIds
    }

    @MainActor func checkCurrent() throws {
        try Task.checkCancellation()
        guard revision == AuthToken.revision, uid == Settings.shared.uid, token == AuthToken.current else {
            throw RepromptError.unavailable("Your account changed. Start this JARVIS request again.")
        }
    }
}
