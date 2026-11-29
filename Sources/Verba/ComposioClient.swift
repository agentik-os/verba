import AppKit
import Foundation
import CoreFoundation
import os

/// Unified-log channel for the connected-apps relay client, in its own category so a connected-apps
/// problem can be read back off a user's machine with:
/// `log stream --predicate 'subsystem == "com.agentik.verba" AND category == "composio"'`
/// (the assembled app's bundle id, set by bundle.sh, is `com.agentik.verba`).
///
/// The subsystem expression is deliberately IDENTICAL to `VerbaLog`'s in Log.swift, fallback
/// included: an unbundled `swift build` binary has no bundle id, and a fallback of our own would
/// put these lines on a different subsystem than every other line the app logs, so one predicate
/// would return half the story in exactly the build a developer uses to reproduce this bug.
/// Declared here rather than as a fifth `VerbaLog` category to keep this fix inside the Composio
/// files. This client used to log NOTHING, which is why a silently empty tool list was impossible
/// to diagnose from a user report.
private let composioLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "run.verba.app",
                                 category: "composio")

// MARK: - Models

/// A connectable app (toolkit) from the Composio catalog, as relayed by verba.run.
struct ComposioApp: Identifiable, Equatable {
    let slug: String
    let name: String
    let cat: String
    /// Connection style: "oauth" → browser flow; "api_key"/"bearer"/"basic" → credential modal;
    /// "none" → connect directly.
    var auth: String = "oauth"
    var id: String { slug }
    /// Composio's hosted app logo (PNG), e.g. https://logos.composio.dev/api/gmail.
    var logoURL: URL? { URL(string: "https://logos.composio.dev/api/\(slug.lowercased())") }
}

/// One credential field a non-OAuth toolkit needs (rendered in the connect modal).
struct ComposioField: Identifiable {
    let name: String
    let label: String
    let description: String
    let required: Bool
    var value: String
    var id: String { name }
}

/// A single executable tool (action) inside a connected toolkit.
struct ComposioTool: Identifiable, Equatable {
    let slug: String
    let name: String
    let description: String
    let toolkit: String
    var id: String { slug }
}

/// One browsable action of an app: what it does + example phrases the user can say to JARVIS.
struct ComposioAction: Identifiable, Equatable {
    let slug: String
    let name: String
    let description: String
    let phrases: [String]
    var id: String { slug }
}

struct ComposioConnectedAccount: Identifiable, Equatable {
    let id: String
    let toolkit: String
    let status: String
    let label: String
}

enum ComposioError: LocalizedError {
    case http(Int, String)
    case badResponse
    /// No app-session token: every relay route that touches the user's own accounts 401s, so say
    /// what to do instead of surfacing a bare "HTTP 401".
    case notSignedIn
    /// The relay answered 200 but the tool itself did not run (Composio reports failure INSIDE the
    /// payload). Carrying it as an error is what keeps a failed write off the "done" path.
    case toolFailed(String, String)
    case browserFailed
    /// `/tools` answered 200 with an EMPTY catalog for toolkits that ARE connected. That is a
    /// FAILURE state, not a steady one (see `syncTools`), so it travels as an error: `refresh()`
    /// rebuilds `lastError` from the problems it collected, and a notice that did not arrive as a
    /// thrown error would be wiped by that rebuild before the banner ever rendered it.
    case toolsEmpty

    var errorDescription: String? {
        switch self {
        case .http(let code, let msg):
            return msg.isEmpty ? String(format: L("Connected apps request failed (HTTP %d)."), code) : msg
        case .badResponse:
            return L("Connected apps returned an unexpected response.")
        case .notSignedIn:
            return L("Sign in to Verba to connect and use your apps.")
        case let .toolFailed(tool, reason):
            let app = ComposioStore.prettyToolName(tool)
            return reason.isEmpty
                ? String(format: L("%@ couldn't complete that."), app)
                : String(format: L("%@ couldn't complete that: %@"), app, reason)
        case .browserFailed:
            return L("Couldn't open your browser to finish connecting.")
        case .toolsEmpty:
            return L("Tools list came back empty; retrying automatically.")
        }
    }
}

// MARK: - Store

/// Client for the Composio relay hosted on verba.run (`/api/composio/*`, backed by
/// @composio/core; the COMPOSIO_API_KEY never leaves the server). Every call is gated
/// by the signed-in app session: `Authorization: Bearer <AuthToken.current>` — same
/// pattern as Reprompter.verbaHosted. The signed-in user IS the Composio entity.
final class ComposioStore: ObservableObject {
    static let shared = ComposioStore()

    /// Catalog of connectable apps (from GET /apps).
    @Published var apps: [ComposioApp] = []
    /// toolkit slug (lowercased) -> connection status ("ACTIVE", "INITIALIZING", …). A toolkit can
    /// have several accounts; we fold them with ACTIVE winning (see `foldConnections`).
    @Published var connections: [String: String] = [:]
    /// Toolkits with an OAuth flow in flight (lowercased). The card shows "Connecting…" while a
    /// slug is here; it's cleared on success, on a terminal failure (denied/expired), on timeout,
    /// or on Cancel — so the Connect button always comes back.
    @Published var pending: Set<String> = []
    /// Cached executable tools of the user's ACTIVE toolkits, refreshed alongside
    /// `refresh()`. Read synchronously by the dictation pipeline to inject connected-app
    /// tools into the Action-mode prompt — never fetched on the dictation hot path.
    @Published var connectedTools: [ComposioTool] = []
    @Published var loading = false
    @Published var lastError: String?
    /// True once a catalog fetch has completed (successfully or not), so the grid can tell
    /// "still loading" apart from "loaded, and this is the bundled fallback".
    @Published var didLoadOnce = false
    /// True only once `/connections` has answered SUCCESSFULLY at least once. Anything that reasons
    /// about "this app isn't connected" must gate on THIS, not on `didLoadOnce`: a transient failure
    /// on the connections half leaves the map empty, and treating that as "nothing is connected"
    /// would refuse every connected-app action the user has.
    @Published private(set) var didLoadConnections = false

    /// Account identities stay separate from aggregate toolkit status; selection is per Verba uid.
    /// The relay's capability flag gates IDs so an older server cannot silently ignore selection.
    @Published private(set) var connectedAccounts: [ComposioConnectedAccount] = []
    @Published private(set) var selectedConnectionIds: [String: String] = [:]
    @Published private(set) var accountSelectionSupported = false
    private var connectTasks: [String: Task<Void, Never>] = [:]
    private var connectAttempts: [String: UUID] = [:]
    private var pendingAccountIds: [String: String] = [:]
    private var connectionsGeneration = 0
    private var selectionOwner = ""

    func accounts(for toolkit: String) -> [ComposioConnectedAccount] {
        connectedAccounts.filter { $0.toolkit == toolkit.uppercased() }
    }

    func selectAccount(toolkit: String, id: String) {
        guard accountSelectionSupported,
              accounts(for: toolkit).contains(where: { $0.id == id && $0.status == "ACTIVE" }) else {
            lastError = L("Update the connected-apps server before choosing an account.")
            return
        }
        selectedConnectionIds[toolkit.uppercased()] = id
        saveSelections()
    }

    /// Called only after a context response passes the captured session check on the main actor.
    @MainActor func noteAccountSelectionSupported() { accountSelectionSupported = true }

    private func saveSelections() {
        guard !selectionOwner.isEmpty else { return }
        UserDefaults.standard.set(selectedConnectionIds, forKey: "composio.accountSelections.\(selectionOwner)")
    }

    private func applyConnections(_ obj: [String: Any]) throws {
        guard let rows = obj["connections"] as? [[String: Any]] else { throw ComposioError.badResponse }
        let owner = Settings.shared.uid
        if owner != selectionOwner {
            selectionOwner = owner
            selectedConnectionIds = UserDefaults.standard.dictionary(forKey: "composio.accountSelections.\(owner)") as? [String: String] ?? [:]
        }
        accountSelectionSupported = (obj["accountSelectionSupported"] as? Bool) == true
        connectedAccounts = rows.compactMap { row in
            guard let id = row["id"] as? String, !id.isEmpty,
                  let toolkit = row["toolkit"] as? String,
                  let status = row["status"] as? String else { return nil }
            return ComposioConnectedAccount(id: id, toolkit: toolkit.uppercased(), status: status.uppercased(),
                label: row["label"] as? String ?? "\(toolkit) (\(id))")
        }
        connections = Self.foldConnections(obj)
        didLoadConnections = true
        // A legacy relay ignores IDs. Never advertise a binding it cannot enforce.
        if !accountSelectionSupported { selectedConnectionIds = [:]; return }
        selectedConnectionIds = selectedConnectionIds.filter { toolkit, id in
            connectedAccounts.contains { $0.toolkit == toolkit && $0.id == id && $0.status == "ACTIVE" }
        }
        for toolkit in Set(connectedAccounts.map(\.toolkit)) {
            let active = accounts(for: toolkit).filter { $0.status == "ACTIVE" }
            if active.count == 1 { selectedConnectionIds[toolkit] = active[0].id }
        }
        saveSelections()
    }

    /// The toolkit set `connectedTools` was fetched for (lowercased). Comparing against it is what
    /// lets the cheap connections reload notice "a new app went ACTIVE" and re-fetch the tools,
    /// without hitting /tools on every one of the 45 poll ticks that change nothing.
    private var toolsToolkits: Set<String> = []

    /// Bumped on every account change. Async work captures it before awaiting and drops its result
    /// if it no longer matches, so a slow answer for the PREVIOUS account cannot repopulate the
    /// caches `resetForAccountChange` just cleared.
    private var accountEpoch = 0

    /// Claimed by every tool sync BEFORE it awaits `/tools`, and re-checked before it commits.
    /// The epoch alone only rejects answers for a PREVIOUS account: two syncs racing for the SAME
    /// account (a disconnect landing right behind a connect) both pass the epoch check, so whichever
    /// response arrived last won, even when it was the older request describing a stale toolkit set.
    /// A monotonic generation makes that impossible — only the newest claim may write the caches.
    private var toolsSyncGeneration = 0

    private static let base = ""   // the hosted relay is not part of the open-source build
    private init() {
        // Returning from an OAuth flow in the browser → re-check connection state.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            // Gate on a session (or an OAuth still in flight), NOT on the catalog: `/apps` is a
            // separate, independently failing request, and when it failed `apps` stayed empty and
            // this observer silently skipped the one refresh the OAuth return depends on.
            guard AuthToken.current != nil || !self.pending.isEmpty else { return }
            self.refreshConnections()
        }
    }

    /// Drop everything scoped to the signed-in account and reject anything still in flight for it.
    /// The store is a singleton, so without this a sign-out (or a switch to another account) kept
    /// the previous user's connection statuses, pending OAuth and executable tools. The PUBLIC
    /// catalog (`apps`, `didLoadOnce`) is deliberately kept: it carries no user data and dropping
    /// it would send the grid back to its bundled fallback for no reason.
    @MainActor
    func resetForAccountChange() {
        accountEpoch &+= 1
        toolsSyncGeneration &+= 1
        connections = [:]
        pending = []
        connectedTools = []
        for task in connectTasks.values { task.cancel() }
        connectTasks = [:]
        connectAttempts = [:]
        pendingAccountIds = [:]
        connectedAccounts = []
        selectedConnectionIds = [:]
        accountSelectionSupported = false
        selectionOwner = ""
        connectionsGeneration &+= 1
        toolsToolkits = []
        toolSchemas = [:]
        didLoadConnections = false
        lastError = nil
    }

    /// True when the toolkit has an active connected account.
    func isConnected(_ toolkitSlug: String) -> Bool {
        (connections[toolkitSlug.lowercased()] ?? "").uppercased() == "ACTIVE"
    }

    /// True while an OAuth flow for the toolkit is in flight (drives the "Connecting…" card state).
    func isConnecting(_ toolkitSlug: String) -> Bool { pending.contains(toolkitSlug.lowercased()) }

    /// Abandon an in-flight connection (user hit Cancel) → the Connect button comes back.
    func cancelConnect(_ toolkitSlug: String) {
        let key = toolkitSlug.lowercased()
        connectTasks.removeValue(forKey: key)?.cancel()
        connectAttempts[key] = nil
        pendingAccountIds[key] = nil
        pending.remove(key)
    }

    /// A tool slug is TOOLKIT_ACTION (GMAIL_SEND_EMAIL) → "Gmail · send email", for error lines and
    /// success announcements that a person can actually read.
    static func prettyToolName(_ tool: String) -> String {
        let parts = tool.split(separator: "_").map(String.init)
        guard let app = parts.first, !app.isEmpty else { return tool }
        let appName = app.prefix(1).uppercased() + app.dropFirst().lowercased()
        let rest = parts.dropFirst().map { $0.lowercased() }.joined(separator: " ")
        return rest.isEmpty ? appName : "\(appName) · \(rest)"
    }

    /// Statuses that mean an account exists and is usable.
    private static func rank(_ s: String) -> Int {
        switch s.uppercased() {
        case "ACTIVE": return 3
        case "INITIALIZING", "INITIATED": return 1
        default: return 0   // EXPIRED / FAILED / INACTIVE / DELETED / …
        }
    }

    /// Fold the /connections payload (which may list SEVERAL accounts per toolkit) into one
    /// status per toolkit, with ACTIVE winning over INITIALIZING/EXPIRED — so a stale EXPIRED row
    /// never masks a live ACTIVE one. Accepts either {connections:{slug:status}} or a row list.
    private static func foldConnections(_ obj: [String: Any]) -> [String: String] {
        var map: [String: String] = [:]
        func put(_ key: String, _ status: String) {
            let k = key.lowercased()
            if map[k] == nil || rank(status) > rank(map[k]!) { map[k] = status }
        }
        if let dict = obj["connections"] as? [String: String] {
            for (k, v) in dict { put(k, v) }
        } else if let rows = obj["connections"] as? [[String: Any]] {
            for row in rows {
                // An unreadable status ranks 0 (not connected). Defaulting it to ACTIVE would fail
                // OPEN and show a Connected badge for an account we know nothing about.
                if let t = row["toolkit"] as? String { put(t, row["status"] as? String ?? "") }
            }
        }
        return map
    }

    // MARK: Refresh (apps + connections)

    /// Reloads the app catalog and the user's connection statuses. The two halves fail
    /// INDEPENDENTLY on purpose: `/apps` is public, so a signed-out user (or an expired session)
    /// still gets the full browsable catalog plus one clear "sign in" line, instead of the old
    /// behaviour where a 401 on /connections threw away the catalog too and left the grid on its
    /// 50-app bundled fallback with no explanation.
    func refresh() {
        Task { @MainActor in
            loading = true
            defer { loading = false; self.didLoadOnce = true }

            var problems: [String] = []

            do {
                let a = try await Self.request("GET", "/apps", requiresAuth: false)
                let rawApps = (a["apps"] as? [[String: Any]]) ?? []
                let parsed: [ComposioApp] = rawApps.compactMap { d in
                    guard let slug = d["slug"] as? String, !slug.isEmpty else { return nil }
                    return ComposioApp(
                        slug: slug,
                        name: d["name"] as? String ?? slug.capitalized,
                        cat: d["cat"] as? String ?? d["category"] as? String ?? "",
                        auth: d["auth"] as? String ?? "oauth"
                    )
                }
                if !parsed.isEmpty { self.apps = parsed }
            } catch {
                composioLog.error("refresh: /apps failed: \(error.localizedDescription, privacy: .public)")
                problems.append(error.localizedDescription)
            }

            let epoch = self.accountEpoch
            self.connectionsGeneration &+= 1
            let generation = self.connectionsGeneration
            do {
                let c = try await Self.request("GET", "/connections")
                // A sign-out / account switch while this was in flight already cleared the caches;
                // writing the old account's answer over them is exactly what the epoch prevents.
                guard epoch == self.accountEpoch else { return }
                guard generation == self.connectionsGeneration else { return }
                try self.applyConnections(c)
                let map = self.connections
                if map.values.contains(where: { $0.uppercased() == "ACTIVE" }) { Gamification.shared.flag(.connectedApp) }

                // Warm the tools cache for ACTIVE toolkits (for the Action-mode prompt). A full
                // refresh always re-fetches (`force`), so an explicit reload still picks up tools
                // that changed server-side for an unchanged set of toolkits.
                try await self.syncTools(active: Self.activeToolkits(map), force: true)
            } catch {
                composioLog.error("refresh: /connections or tools warm-up failed: \(error.localizedDescription, privacy: .public)")
                problems.append(error.localizedDescription)
            }

            guard epoch == self.accountEpoch else { return }
            self.lastError = problems.isEmpty ? nil : problems.joined(separator: " ")
        }
    }

    // MARK: Connect

    func connect(toolkitSlug: String, auth: String = "oauth") {
        beginConnect(toolkitSlug: toolkitSlug, auth: auth, fields: nil)
    }

    private func beginConnect(toolkitSlug: String, auth: String, fields: [String: String]?) {
        let key = toolkitSlug.lowercased()
        cancelConnect(key)
        let attempt = UUID(), epoch = accountEpoch
        connectAttempts[key] = attempt
        pending.insert(key)
        lastError = nil
        connectTasks[key] = Task { @MainActor in
            defer {
                if connectAttempts[key] == attempt {
                    connectAttempts[key] = nil
                    pendingAccountIds[key] = nil
                    connectTasks[key] = nil
                    pending.remove(key)
                }
            }
            do {
                try checkConnect(key, attempt: attempt, epoch: epoch)
                guard auth != "none" else { throw ComposioError.http(403, L("This app isn't enabled in Verba yet.")) }
                var body: [String: Any] = ["toolkit": toolkitSlug, "auth": auth]
                if let fields { body["fields"] = fields }
                let obj = try await Self.request("POST", "/connect", body: body)
                try checkConnect(key, attempt: attempt, epoch: epoch)
                guard let id = obj["id"] as? String, !id.isEmpty else { throw ComposioError.badResponse }
                pendingAccountIds[key] = id
                if let raw = (obj["redirectUrl"] as? String) ?? (obj["redirect_url"] as? String), !raw.isEmpty {
                    guard let url = URL(string: raw), url.scheme?.lowercased() == "https", url.host != nil else {
                        throw ComposioError.badResponse
                    }
                    guard NSWorkspace.shared.open(url) else { throw ComposioError.browserFailed }
                }
                // Poll the newly returned account ID, never a pre-existing ACTIVE account.
                // An absolute deadline also bounds slow requests; retries are sequential.
                let deadline = Date().addingTimeInterval(90)
                while Date() < deadline {
                    try checkConnect(key, attempt: attempt, epoch: epoch)
                    let c = try await Self.request("GET", "/connections", timeout: min(12, max(1, deadline.timeIntervalSinceNow)))
                    try checkConnect(key, attempt: attempt, epoch: epoch)
                    try applyConnections(c)
                    if let account = connectedAccounts.first(where: { $0.id == id && $0.toolkit == toolkitSlug.uppercased() }) {
                        if account.status == "ACTIVE" {
                            if accountSelectionSupported { selectAccount(toolkit: toolkitSlug, id: id) }
                            Gamification.shared.flag(.connectedApp)
                            try? await syncTools(active: Self.activeToolkits(connections), force: true)
                            return
                        }
                        if ["FAILED", "EXPIRED", "INACTIVE", "DELETED", "ERROR"].contains(account.status) {
                            throw ComposioError.http(409, L("That connection didn't go through. Try connecting again."))
                        }
                    }
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                }
                throw ComposioError.http(408, L("The connection wasn't finished in the browser. Try again when you're ready."))
            } catch {
                guard epoch == accountEpoch, connectAttempts[key] == attempt, !Task.isCancelled else { return }
                lastError = error.localizedDescription
            }
        }
    }

    private func checkConnect(_ key: String, attempt: UUID, epoch: Int) throws {
        try Task.checkCancellation()
        guard epoch == accountEpoch, connectAttempts[key] == attempt else { throw CancellationError() }
    }

    /// The credential fields a non-OAuth toolkit needs (GET /connect-fields), for the connect modal.
    /// THROWS rather than returning [] on failure: an empty list and a failed request look identical
    /// to the modal, and swallowing the reason is what made it show a dead "try again" with no cause.
    func connectFields(toolkitSlug: String, auth: String) async throws -> [ComposioField] {
        let tk = toolkitSlug.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? toolkitSlug
        let sc = auth.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? auth
        let obj = try await Self.request("GET", "/connect-fields?toolkit=\(tk)&scheme=\(sc)", requiresAuth: false)
        guard let raw = obj["fields"] as? [[String: Any]] else { return [] }
        return raw.compactMap { d in
            guard let name = d["name"] as? String, !name.isEmpty else { return nil }
            return ComposioField(
                name: name,
                label: d["label"] as? String ?? name,
                description: d["description"] as? String ?? "",
                required: d["required"] as? Bool ?? true,
                value: d["default"] as? String ?? ""
            )
        }
    }

    /// Submit credentials through the same cancellable, account-bound connection flow.
    func connectWithCredentials(toolkitSlug: String, auth: String, fields: [String: String]) {
        beginConnect(toolkitSlug: toolkitSlug, auth: auth, fields: fields)
    }

    func refreshConnections() { Task { @MainActor in await reloadConnections() } }

    @MainActor
    private func reloadConnections() async {
        let epoch = accountEpoch
        connectionsGeneration &+= 1
        let generation = connectionsGeneration
        do {
            let c = try await Self.request("GET", "/connections")
            guard epoch == accountEpoch, generation == connectionsGeneration else { return }
            try applyConnections(c)
            try await syncTools(active: Self.activeToolkits(connections))
        } catch {
            guard epoch == accountEpoch, !Task.isCancelled else { return }
            composioLog.error("connections reload failed: \(error.localizedDescription, privacy: .public)")
            lastError = error.localizedDescription
        }
    }

    /// Removing one account is explicit. Removing every account requires the view's confirmation.
    func disconnect(toolkitSlug: String, connectedAccountId: String? = nil, allAccounts: Bool = false) {
        let key = toolkitSlug.lowercased(), epoch = accountEpoch
        cancelConnect(key)
        let rows = accounts(for: toolkitSlug)
        guard accountSelectionSupported || (rows.count <= 1 && !allAccounts) else {
            lastError = L("Update the connected-apps server before disconnecting a selected account.")
            return
        }
        var body: [String: Any] = ["toolkit": toolkitSlug]
        if accountSelectionSupported {
            if allAccounts { body["allAccounts"] = true }
            else if let id = connectedAccountId ?? rows.first?.id { body["connectedAccountId"] = id }
        }
        Task { @MainActor in
            var failure: String?
            do {
                guard epoch == accountEpoch else { return }
                let obj = try await Self.request("POST", "/disconnect", body: body)
                if (obj["ok"] as? Bool) != true { throw ComposioError.badResponse }
            } catch { failure = error.localizedDescription }
            guard epoch == accountEpoch else { return }
            await reloadConnections()
            guard epoch == accountEpoch else { return }
            lastError = failure
        }
    }

    // MARK: Tools

    /// Lists an app's actions with example phrases (GET /actions?toolkit=X) — for the app detail view.
    /// THROWS on failure so the sheet can say WHY it's empty instead of claiming the app has no
    /// actions (which is what a swallowed network error used to look like).
    func actions(for toolkit: String) async throws -> [ComposioAction] {
        let tk = toolkit.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? toolkit
        let obj = try await Self.request("GET", "/actions?toolkit=\(tk)", requiresAuth: false)
        guard let raw = obj["actions"] as? [[String: Any]] else { return [] }
        return raw.compactMap { d in
            guard let slug = d["slug"] as? String else { return nil }
            return ComposioAction(
                slug: slug,
                name: d["name"] as? String ?? slug,
                description: d["description"] as? String ?? "",
                phrases: (d["phrases"] as? [String]) ?? []
            )
        }
    }

    /// Lists the executable tools for the given toolkits (GET /tools?toolkits=a,b).
    /// THROWS so a failed refresh keeps the PREVIOUS cache instead of silently emptying the
    /// connected-app tool list the Action-mode prompt is built from.
    func tools(for toolkits: [String]) async throws -> [ComposioTool] {
        guard !toolkits.isEmpty else { return [] }
        // An empty fallback would send `toolkits=`, which the route reads as "ALL my active
        // toolkits" — a silently different query. Keep the raw list instead.
        let joined = toolkits.joined(separator: ",")
        let qs = joined.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? joined
        let obj = try await Self.request("GET", "/tools?toolkits=\(qs)")
        guard let raw = obj["tools"] as? [[String: Any]] else { return [] }
        return raw.compactMap { d in
            guard let slug = d["slug"] as? String else { return nil }
            return ComposioTool(
                slug: slug,
                name: d["name"] as? String ?? slug,
                description: d["description"] as? String ?? "",
                toolkit: d["toolkit"] as? String ?? ""
            )
        }
    }

    /// The toolkits of a folded connections map that are usable right now (lowercased by `fold`).
    private static func activeToolkits(_ map: [String: String]) -> [String] {
        map.filter { $0.value.uppercased() == "ACTIVE" }.map(\.key)
    }

    /// Bring `connectedTools` in line with the toolkits that are ACTIVE right now.
    ///
    /// Both refresh paths go through here so the Action-mode tool cache can never drift from the
    /// badges again. It re-fetches only when the toolkit SET changed (or on `force`), because
    /// `reloadConnections` runs on every focus and on all 45 ticks of the OAuth poll, and a /tools
    /// round-trip per tick would be pure waste while the set is unchanged.
    ///
    /// Throws like `tools(for:)` so a full refresh can still report WHY the warm-up failed; a
    /// failure deliberately leaves both the previous cache and `toolsToolkits` alone, so the next
    /// sync retries instead of the Action prompt losing every connected app to one flaky request.
    ///
    /// An empty answer for a NON-empty toolkit set is treated as a failure too, with one difference:
    /// `connectedTools` IS emptied (the UI must not claim tools the relay just said are not there),
    /// but `toolsToolkits` is still left unrecorded so the retry happens. Recording it was the latch
    /// that kept Action mode toolless until the next app launch.
    @MainActor
    private func syncTools(active: [String], force: Bool = false) async throws {
        let want = Set(active.map { $0.lowercased() })
        guard force || want != toolsToolkits else { return }
        // Claim the caches for THIS sync: every request already in flight is now stale and will
        // refuse to commit below. Claimed before the empty-set branch too, so clearing the cache
        // can't be undone by an older fetch that lands after it.
        toolsSyncGeneration &+= 1
        let generation = toolsSyncGeneration
        guard !want.isEmpty else {
            connectedTools = []
            toolsToolkits = []
            composioLog.log("tools sync: no active toolkit, cache cleared")
            return
        }
        let epoch = accountEpoch
        let mode = force ? "force" : "changed"
        composioLog.log("tools sync: fetching for \(want.count, privacy: .public) toolkit(s) reason=\(mode, privacy: .public)")
        let fetched: [ComposioTool]
        do {
            fetched = try await tools(for: want.sorted())
        } catch {
            // Both caches are deliberately left alone (see the doc comment), so the next sync
            // retries. Logged because this failed in complete silence before.
            composioLog.error("tools sync: fetch failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        guard epoch == accountEpoch else { return }   // signed out / switched account mid-fetch
        guard generation == toolsSyncGeneration else { return }   // a newer sync superseded this one
        connectedTools = fetched
        // An EMPTY catalog for toolkits that ARE connected is a FAILURE state, not a steady one.
        // Recording `want` here is what latched the bug: the next cheap reload saw
        // `want == toolsToolkits`, skipped the fetch, and Action mode stayed toolless until the app
        // was restarted, while Settings kept showing every connection. So publish the honest empty
        // list, leave `toolsToolkits` mismatched so every later reload retries, and say so out loud.
        guard !fetched.isEmpty else {
            composioLog.error("tools sync: EMPTY result for \(want.count, privacy: .public) connected toolkit(s), not latching, will retry")
            let notice = ComposioError.toolsEmpty
            lastError = notice.localizedDescription
            throw notice
        }
        toolsToolkits = want
        // Retract our OWN "retrying automatically" notice now that the retry has worked. The cheap
        // reload swallows the throw above (`try?`), so this success path is the only thing that can
        // ever take that banner down: without it, one empty tick mid-poll left a stale line
        // promising a retry that had already succeeded, for the rest of the session. Matched on the
        // exact text so a connect, disconnect or catalog error someone else put there is untouched.
        if lastError == ComposioError.toolsEmpty.localizedDescription { lastError = nil }
        composioLog.log("tools sync: \(fetched.count, privacy: .public) tool(s) for \(want.count, privacy: .public) toolkit(s)")
    }

    // MARK: Execute

    /// Executes a tool (POST /execute) and returns ONE readable line for the feed.
    ///
    /// Two things this deliberately does that the previous version didn't:
    ///  1. It treats an in-payload failure as a failure. Composio answers HTTP 200 with
    ///     `{successful:false, error:…}` when the tool itself refused (bad recipient, missing
    ///     scope, revoked token). Returning that payload as the success string is exactly how a
    ///     write that never happened got a green checkmark and a "Done." in the JARVIS feed.
    ///  2. It reports a sentence, not a JSON dump. The raw payload is ids and etags.
    func execute(tool: String, arguments: [String: Any], connectedAccountId: String? = nil,
                 expectedToken: String? = nil, expectedRevision: UUID? = nil) async throws -> String {
        try Task.checkCancellation()
        if let expectedToken, expectedToken != AuthToken.current { throw CancellationError() }
        if let expectedRevision, expectedRevision != AuthToken.revision { throw CancellationError() }
        if connectedAccountId != nil && !accountSelectionSupported {
            throw ComposioError.http(409, L("Update the connected-apps server before using a selected account."))
        }
        if !accountSelectionSupported, let toolkit = connectedTools.first(where: { $0.slug == tool })?.toolkit,
           accounts(for: toolkit).filter({ $0.status == "ACTIVE" }).count > 1 {
            throw ComposioError.http(409, L("Choose one account after the connected-apps server is updated."))
        }
        var body: [String: Any] = ["tool": tool, "arguments": try normalizedArguments(arguments, tool: tool)]
        if let connectedAccountId { body["connectedAccountId"] = connectedAccountId }
        // 300s matches the route's own maxDuration: a shorter client deadline abandons a write the
        // relay may still be performing, and the user is then invited to send it twice.
        let obj: [String: Any]
        do {
            obj = try await Self.request("POST", "/execute", body: body, timeout: 300,
                                         expectedToken: expectedToken, expectedRevision: expectedRevision)
        } catch is CancellationError {
            throw ComposioError.toolFailed(tool, L("The request was interrupted. Check the destination app before retrying; it may already have completed."))
        } catch let error as URLError {
            throw ComposioError.toolFailed(tool, L("The connection was interrupted. Check the destination app before retrying; the action may already have completed.") + " " + error.localizedDescription)
        }
        if (obj["ok"] as? Bool) == false {
            throw ComposioError.toolFailed(tool, (obj["error"] as? String) ?? "")
        }
        if let payload = obj["result"] as? [String: Any] {
            if (payload["successful"] as? Bool) == false || (payload["success"] as? Bool) == false {
                throw ComposioError.toolFailed(tool, Self.errorText(payload) ?? "")
            }
            let data = payload["data"] as? [String: Any]
            // Composio nests the tool's own error under `data` for several toolkits, so a payload
            // can carry a failure while the envelope looks clean.
            if let err = Self.errorText(payload) ?? Self.errorText(data ?? [:]) {
                throw ComposioError.toolFailed(tool, err)
            }
            return Self.summarize(tool: tool, data: data ?? payload)
        }
        if let s = obj["result"] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return s
        }
        // Anything else (a bare list, a number) still counts as a run — but a 200 carrying neither
        // `ok` nor a result is not evidence that anything happened, and must not read as success.
        guard (obj["ok"] as? Bool) == true || obj["result"] != nil else { throw ComposioError.badResponse }
        return Self.summarize(tool: tool, data: obj["result"] ?? [String: Any]())
    }

    /// Input schemas of the tools the planner considered, keyed by tool slug, cached from
    /// `/agent-context`. Used ONLY to re-type arguments on the way out (see `retyped`).
    private var toolSchemas: [String: [String: Any]] = [:]

    /// Remember the tool schemas the planner was given, so execution can undo the flattening the
    /// action model imposes. Called by ActionAgentClient after each context fetch.
    func cacheToolSchemas(_ schemas: [String: Any]) {
        for (slug, spec) in schemas {
            if let dict = spec as? [String: Any] { toolSchemas[slug] = dict }
        }
    }

    /// Undo the flattening `Pipeline.parseAgenticAction` performs. `VerbaAction.composio` carries
    /// `[String: String]` so the action stays Codable and printable in the confirmation card, which
    /// turns every array, object, number and boolean argument into TEXT. Nothing downstream re-types
    /// it (website/app/api/composio/execute/route.ts forwards `arguments` verbatim), so Composio
    /// rejected those calls against the tool schema — including the ones the planner's own repair
    /// pass had just fixed.
    ///
    /// The tool's SCHEMA decides, never the string's shape: a value is converted only where the tool
    /// declares that type. That is what makes it safe to fix "42" and "true", which a shape-based
    /// guess would corrupt whenever the field is genuinely a string. With no schema cached, only
    /// unambiguous containers are restored.
    private func retyped(_ arguments: [String: Any], tool: String) -> [String: Any] {
        let props = (toolSchemas[tool]?["properties"] as? [String: Any]) ?? [:]
        var out: [String: Any] = [:]
        for (key, value) in arguments {
            guard let text = value as? String else { out[key] = value; continue }
            let declared = ((props[key] as? [String: Any])?["type"] as? String)?.lowercased()
            out[key] = Self.coerce(text, to: declared) ?? value
        }
        return out
    }

    func normalizedArguments(_ arguments: [String: Any], tool: String) throws -> [String: Any] {
        guard let schema = toolSchemas[tool] else {
            throw ComposioError.toolFailed(tool, L("The input schema is unavailable. Start this request again so Verba can verify its fields."))
        }
        let normalized = retyped(arguments, tool: tool)
        let problems = Self.argumentProblems(normalized, schema: schema)
        if !problems.isEmpty { throw ComposioError.toolFailed(tool, problems.joined(separator: " ")) }
        return normalized
    }

    /// Shared by planning, form review and execution. Report the field that can be corrected;
    /// the same recursive predicate decides all three gates, so a shallow repair cannot pass one.
    static func argumentProblems(_ value: Any, schema: [String: Any], path: String = "arguments", depth: Int = 0) -> [String] {
        guard !matchesSchema(value, schema: schema) else { return [] }
        guard depth < 24 else { return ["\(path): " + L("This value is nested too deeply.")] }
        var problems: [String] = []
        if let object = value as? [String: Any] {
            let properties = schema["properties"] as? [String: [String: Any]] ?? [:]
            for key in schema["required"] as? [String] ?? [] where object[key] == nil {
                problems.append("\(path).\(key): " + L("This field is required."))
            }
            for key in object.keys.sorted() {
                if let spec = properties[key] {
                    problems += argumentProblems(object[key]!, schema: spec, path: "\(path).\(key)", depth: depth + 1)
                } else if (schema["additionalProperties"] as? Bool) == false {
                    problems.append("\(path).\(key): " + L("This field is not supported by the tool."))
                }
            }
        }
        if let list = value as? [Any], let spec = schema["items"] as? [String: Any] {
            for (index, child) in list.enumerated() {
                problems += argumentProblems(child, schema: spec, path: "\(path)[\(index)]", depth: depth + 1)
                if problems.count >= 8 { break }
            }
        }
        if problems.isEmpty {
            if let allowed = schema["enum"] as? [Any] {
                problems.append("\(path): " + L("Choose an allowed value:") + " " + allowed.prefix(8).map { String(describing: $0) }.joined(separator: ", "))
            } else {
                let types = (schema["type"] as? [String]) ?? (schema["type"] as? String).map { [$0] } ?? []
                problems.append("\(path): " + (types.isEmpty ? L("This value does not match the tool's input schema.") : L("Check this field's required type and constraints:") + " " + types.joined(separator: " / ")))
            }
        }
        return Array(problems.prefix(8))
    }

    /// Validate JSON values recursively without NSNumber's Bool/number bridging ambiguity.
    /// The relay validates again against current authoritative metadata before any SDK execution.
    static func matchesSchema(_ value: Any, schema: [String: Any], depth: Int = 0) -> Bool {
        guard depth < 32 else { return false }
        if let variants = schema["allOf"] as? [[String: Any]], !variants.allSatisfy({ matchesSchema(value, schema: $0, depth: depth + 1) }) { return false }
        if let variants = schema["anyOf"] as? [[String: Any]], !variants.contains(where: { matchesSchema(value, schema: $0, depth: depth + 1) }) { return false }
        if let variants = schema["oneOf"] as? [[String: Any]], variants.filter({ matchesSchema(value, schema: $0, depth: depth + 1) }).count != 1 { return false }
        if let denied = schema["not"] as? [String: Any], matchesSchema(value, schema: denied, depth: depth + 1) { return false }
        let isNull = value is NSNull
        let number = value as? NSNumber
        let isBoolean = number.map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
        func hasType(_ type: String) -> Bool {
            switch type {
            case "null": return isNull
            case "boolean": return isBoolean
            case "number": return !isBoolean && number?.doubleValue.isFinite == true
            case "integer": return !isBoolean && number?.doubleValue.isFinite == true && number!.doubleValue.rounded() == number!.doubleValue
            case "string": return value is String
            case "array": return value is [Any]
            case "object": return value is [String: Any]
            default: return true
            }
        }
        let types = (schema["type"] as? [String]) ?? (schema["type"] as? String).map { [$0] } ?? []
        if isNull && (schema["nullable"] as? Bool) == true { return true }
        if !types.isEmpty && !types.contains(where: hasType) { return false }
        func equalJSON(_ a: Any, _ b: Any) -> Bool {
            // JSONSerialization distinguishes true from 1, unlike NSNumber.isEqual.
            let options: JSONSerialization.WritingOptions = [.fragmentsAllowed, .sortedKeys]
            return (try? JSONSerialization.data(withJSONObject: a, options: options)) == (try? JSONSerialization.data(withJSONObject: b, options: options))
        }
        if let values = schema["enum"] as? [Any], !values.contains(where: { equalJSON(value, $0) }) { return false }
        if let constant = schema["const"], !equalJSON(value, constant) { return false }
        if let dict = value as? [String: Any] {
            for key in schema["required"] as? [String] ?? [] { if dict[key] == nil { return false } }
            let properties = schema["properties"] as? [String: [String: Any]] ?? [:]
            for (key, child) in dict {
                if let spec = properties[key] {
                    if !matchesSchema(child, schema: spec, depth: depth + 1) { return false }
                } else if (schema["additionalProperties"] as? Bool) == false { return false }
                else if let spec = schema["additionalProperties"] as? [String: Any], !matchesSchema(child, schema: spec, depth: depth + 1) { return false }
            }
        }
        if let list = value as? [Any] {
            if let min = schema["minItems"] as? Int, list.count < min { return false }
            if let max = schema["maxItems"] as? Int, list.count > max { return false }
            if let spec = schema["items"] as? [String: Any], !list.allSatisfy({ matchesSchema($0, schema: spec, depth: depth + 1) }) { return false }
        }
        if let text = value as? String {
            if let min = schema["minLength"] as? Int, text.unicodeScalars.count < min { return false }
            if let max = schema["maxLength"] as? Int, text.unicodeScalars.count > max { return false }
        }
        if let number, !isBoolean {
            if let min = schema["minimum"] as? Double, number.doubleValue < min { return false }
            if let max = schema["maximum"] as? Double, number.doubleValue > max { return false }
        }
        return true
    }

    /// One argument, converted to the type the schema declares. Returns nil to keep the string.
    private static func coerce(_ text: String, to declared: String?) -> Any? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        func json() -> Any? {
            guard let data = t.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        }
        switch declared {
        case "string":
            return nil                                   // declared text stays text, always
        case "array":
            return (json() as? [Any])
        case "object":
            return (json() as? [String: Any])
        case "boolean":
            if ["true", "yes", "1"].contains(t.lowercased()) { return true }
            if ["false", "no", "0"].contains(t.lowercased()) { return false }
            return nil
        case "integer":
            return Int(t)
        case "number":
            return Double(t)
        default:
            // Unknown or absent schema: only a well-formed container is unambiguous enough to fix.
            let container = (t.hasPrefix("[") && t.hasSuffix("]")) || (t.hasPrefix("{") && t.hasSuffix("}"))
            guard container, let parsed = json(), parsed is [Any] || parsed is [String: Any] else { return nil }
            return parsed
        }
    }

    /// A non-empty error string carried inside a 200 payload, if any.
    private static func errorText(_ payload: [String: Any]) -> String? {
        // Deliberately NOT "message": a successful payload often carries one, and reading it as a
        // failure would turn a completed write into a false error — worse than a noisy success.
        for key in ["error", "errorMessage"] {
            if let s = payload[key] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return String(t.prefix(240)) }
            }
        }
        return nil
    }

    /// One human sentence for a successful tool run, with a useful reference when the payload
    /// carries one (a message id, a permalink, a created record's url).
    private static func summarize(tool: String, data: Any) -> String {
        // A tool that only READS says how much it found. Reads normally go through /agent-reads, but
        // a planner that mis-buckets one into a proposed action would otherwise answer "Done." and
        // throw the answer away.
        if ActionAgentClient.isReadShaped(tool), let found = readDigest(data) {
            return String(format: L("%@: %@"), prettyToolName(tool), found)
        }
        let base = String(format: L("Done in %@."), prettyToolName(tool))
        guard let d = data as? [String: Any] else { return base }
        for key in ["permalink", "html_url", "htmlUrl", "url", "link", "webViewLink"] {
            if let s = d[key] as? String, !s.isEmpty { return "\(base) \(s)" }
        }
        for key in ["title", "subject", "name", "summary"] {
            if let s = d[key] as? String, !s.isEmpty { return "\(base) \u{201C}\(s.prefix(80))\u{201D}" }
        }
        return base
    }

    /// A one-line digest of a read result: how many items, and what the first one is called.
    private static func readDigest(_ data: Any) -> String? {
        var items: [Any]?
        if let list = data as? [Any] { items = list }
        else if let d = data as? [String: Any] {
            items = d.values.compactMap { $0 as? [Any] }.max(by: { $0.count < $1.count })
        }
        guard let items, !items.isEmpty else { return nil }
        var line = String(format: L("%d result(s)"), items.count)
        if let first = items.first as? [String: Any] {
            for key in ["title", "subject", "name", "summary", "text"] {
                if let s = first[key] as? String, !s.isEmpty {
                    line += " · \u{201C}\(s.prefix(60))\u{201D}"
                    break
                }
            }
        }
        return line
    }

    // MARK: HTTP plumbing

    /// One JSON round-trip to the relay. Throws ComposioError.http on non-2xx, surfacing the
    /// server's {error} message when present (same style as Reprompter).
    ///
    /// `requiresAuth: false` is for the routes that carry no user data (`/apps`, `/actions`,
    /// `/connect-fields` — none of them call requireUid server-side). Sending an empty
    /// `Bearer ` on those is what made a signed-out user lose the whole browsable catalog to a
    /// 401; sending it on the others produced a bare "HTTP 401" instead of "sign in".
    private static func request(_ method: String, _ path: String,
                                body: [String: Any]? = nil,
                                requiresAuth: Bool = true,
                                timeout: TimeInterval = 120,
                                expectedToken: String? = nil, expectedRevision: UUID? = nil) async throws -> [String: Any] {
        guard let url = URL(string: base + path) else { throw ComposioError.badResponse }
        try Task.checkCancellation()
        let token = expectedToken ?? AuthToken.current
        let revision = expectedRevision ?? AuthToken.revision
        if requiresAuth, revision != AuthToken.revision || token != AuthToken.current { throw CancellationError() }
        if requiresAuth, (token ?? "").isEmpty { throw ComposioError.notSignedIn }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        if let token, !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        req.timeoutInterval = timeout
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }

        let (data, resp) = try await URLSession.shared.data(for: req)
        try Task.checkCancellation()
        if requiresAuth, revision != AuthToken.revision || token != AuthToken.current { throw CancellationError() }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            if code == 401 { throw ComposioError.notSignedIn }
            let msg = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
            let fallback = String((String(data: data, encoding: .utf8) ?? "").prefix(240))
            throw ComposioError.http(code, msg ?? fallback)
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ComposioError.badResponse
        }
        return obj
    }
}
