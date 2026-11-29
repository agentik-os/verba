import AppKit
import AuthenticationServices
import Foundation

/// The app-session token (HMAC-signed by verba.run at sign-in). It proves "this device
/// belongs to <email>/<code>" to the protected API routes and to Convex device
/// registration. Keychain-persisted; cleared on sign-out.
enum AuthToken {
    private static let revisionLock = NSLock()
    private static var generation = UUID()
    static var revision: UUID { revisionLock.lock(); defer { revisionLock.unlock() }; return generation }
    static var current: String? {
        let t = Keychain.get("app_session_token")
        return (t?.isEmpty == false) ? t : nil
    }
    static func set(_ t: String?) {
        revisionLock.lock(); generation = UUID(); revisionLock.unlock()
        Keychain.set(t ?? "", for: "app_session_token")
    }
    static func bearer(_ req: inout URLRequest) {
        if let t = current { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
    }
}

/// Real sign-in via the web: opens the Clerk-hosted sign-in/sign-up page on verba.run
/// (Google, email, etc.), and captures the authenticated email through a `verba://`
/// callback. No mock, the account is created in Clerk, and the affiliate ref is linked
/// server-side during the flow.
final class AuthSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = AuthSession()
    private var session: ASWebAuthenticationSession?

    /// Starts the hosted flow. Completion gets the verified email (or nil if cancelled).
    func signIn(completion: @escaping (String?) -> Void) {
        completion(nil)   // open source: there is no Verba account
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.windows.first(where: { $0.isVisible }) ?? NSApp.windows.first ?? ASPresentationAnchor()
    }

    /// The clean inverse of `signIn`: detach the account from this device. Clears the
    /// account identity (proEmail + referralCode) so `uid` reverts to the device-minted
    /// uid, drops Pro, and re-keys the uid-scoped data (Leaderboard, History) the same way
    /// sign-in did, just in the other direction. It deliberately does NOT touch the user's
    /// local notes / transcripts / to-dos, sign-out is an account detach, not a data wipe.
    @MainActor
    func signOut() {
        let old = Settings.shared.uid
        AuthToken.set(nil)                          // drop the app-session token (the device secret stays: it still authenticates the device uid)
        ComposioStore.shared.resetForAccountChange()  // connected apps belong to the account, not the device: drop their statuses, pending OAuth and cached tools
        Settings.shared.referralCode = ""           // empty referral → uid resolves to the device-minted "anon-…" uid
        Settings.shared.proEmail = ""
        Settings.shared.isPro = false               // Pro is account-bound; signing out drops the entitlement
        Settings.shared.needsReauth = false
        if old != Settings.shared.uid {
            Leaderboard.remove(uid: old)            // drop the account-uid score row
            if Settings.shared.showOnLeaderboard {
                Leaderboard.submit()                // re-submit under the device uid (username is local, so this is safe)
            }
            // Note: History push/pull are account-only (they guard on proEmail), so once
            // signed out the local history simply stays local. We keep the user's notes,
            // transcripts and to-dos untouched, this is an account detach, not a data wipe.
        }
    }
}
