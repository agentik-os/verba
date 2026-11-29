import Foundation

/// A text and image Codex backend. Authentication stays in Codex's own credential store.
/// Each operation owns an ephemeral app-server session, so cancelling one dictation cannot
/// interrupt another, and neither transcripts nor Verba instructions enter a coding thread.
enum CodexClient {
    /// A separate Codex profile prevents coding instructions, tools and sign-in changes from
    /// crossing between Verba and the user's CLI/editor. Codex itself owns this profile's auth.
    static var homeDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Verba/Codex", isDirectory: true)
    }

    struct Account {
        let email: String
        let plan: String
        var label: String { [email, plan].filter { !$0.isEmpty }.joined(separator: " · ") }
    }
    struct Model: Identifiable {
        let id: String
        let name: String
        let isDefault: Bool
        let efforts: [String]
    }
    struct Status {
        let account: Account?
        let models: [Model]
        let usesAPIKey: Bool
    }
    enum Failure: LocalizedError {
        case notInstalled, signedOut, apiKeyAccount, disconnected, timedOut, empty, toolAttempt
        case server(String)
        var errorDescription: String? {
            switch self {
            case .notInstalled: return "Codex was not found. Install Codex CLI, then refresh in Settings ▸ AI rewriting ▸ Codex."
            case .signedOut: return "Connect your ChatGPT account in Settings ▸ AI rewriting ▸ Codex."
            case .apiKeyAccount: return "Codex is using an API key. Connect with ChatGPT to use the Codex backend on your plan."
            case .disconnected: return "Codex stopped before returning a result. Refresh the connection and try again."
            case .timedOut: return "Codex took too long. Try again or choose a faster model in AI rewriting."
            case .empty: return "Codex returned no text. Your original text has been kept. Try again."
            case .toolAttempt: return "Codex requested a tool outside Verba's action flow. Nothing was approved. Try again."
            case .server(let message): return "Codex: \(String(message.prefix(400)))"
            }
        }
    }

    static var binaryPath: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dirs = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let candidates = dirs.map { $0 + "/codex" } + [
            "/Applications/ChatGPT.app/Contents/Resources/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "\(home)/Applications/Codex.app/Contents/Resources/codex",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func status() async throws -> Status {
        try await withSession(timeout: 30) { session in
            let result = try await session.request("account/read", ["refreshToken": false])
            let raw = result["account"] as? [String: Any]
            let account = account(from: raw)
            var models: [Model] = []
            if account != nil {
                var cursor: String?
                repeat {
                    var params: [String: Any] = ["limit": 100]
                    if let cursor { params["cursor"] = cursor }
                    let page = try await session.request("model/list", params)
                    for item in page["data"] as? [[String: Any]] ?? [] {
                        guard item["hidden"] as? Bool != true, let id = item["model"] as? String else { continue }
                        let efforts = (item["supportedReasoningEfforts"] as? [[String: Any]] ?? []).compactMap { $0["reasoningEffort"] as? String }
                        models.append(Model(id: id, name: item["displayName"] as? String ?? id,
                                            isDefault: item["isDefault"] as? Bool ?? false, efforts: efforts))
                    }
                    cursor = page["nextCursor"] as? String
                } while cursor != nil
            }
            return Status(account: account, models: models, usesAPIKey: raw?["type"] as? String == "apiKey")
        }
    }

    static func login(openURL: @escaping @Sendable (URL) async -> Void) async throws {
        try await withSession(timeout: 300) { session in
            let result = try await session.request("account/login/start", ["type": "chatgpt"])
            guard let raw = result["authUrl"] as? String, let url = URL(string: raw),
                  url.scheme == "https", let host = url.host,
                  host == "chatgpt.com" || host.hasSuffix(".openai.com") else {
                throw Failure.server("Codex did not return a valid sign-in URL.")
            }
            await openURL(url)
            guard let loginID = result["loginId"] as? String else { throw Failure.disconnected }
            while let event = try await session.nextEvent() {
                guard event["method"] as? String == "account/login/completed",
                      let params = event["params"] as? [String: Any],
                      params["loginId"] as? String == loginID else { continue }
                guard params["success"] as? Bool == true else {
                    throw Failure.server(params["error"] as? String ?? "Sign-in did not complete. Try again.")
                }
                return
            }
            throw Failure.disconnected
        }
    }

    static func logout() async throws {
        try await withSession(timeout: 30) { session in
            _ = try await session.request("account/logout", [:])
        }
    }

    static func complete(system: String, user: String, model: String, effort: String = "",
                         fast: Bool = false, imagePNG: Data? = nil, timeout: TimeInterval = 180) async throws -> String {
        try await withSession(timeout: timeout) { session in
            try await complete(in: session, system: system, user: user, model: model, effort: effort, fast: fast, imagePNG: imagePNG)
        }
    }

    // Shared by real sessions and the isolated protocol regression harness.
    static func complete(in session: CodexSession, system: String, user: String,
                         model: String, effort: String = "", fast: Bool = false, imagePNG: Data? = nil) async throws -> String {
        let result = try await session.request("account/read", ["refreshToken": false])
        let raw = result["account"] as? [String: Any]
        if raw?["type"] as? String == "apiKey" { throw Failure.apiKeyAccount }
        guard account(from: raw) != nil else { throw Failure.signedOut }

        let threadID = try await startThread(in: session, system: system, model: model, fast: fast)
        var inputs: [[String: Any]] = [["type": "text", "text": user]]
        if let imagePNG { inputs.append(["type": "image", "url": "data:image/png;base64," + imagePNG.base64EncodedString()]) }
        var turn: [String: Any] = ["threadId": threadID, "input": inputs]
        if fast { turn["serviceTier"] = "fast" }
        if !effort.isEmpty { turn["effort"] = effort }
        _ = try await session.request("turn/start", turn)
        var finalText = ""
        while let event = try await session.nextEvent() {
            let method = event["method"] as? String ?? ""
            let p = event["params"] as? [String: Any] ?? [:]
            guard p["threadId"] as? String == threadID else { continue }
            if method == "item/completed", let item = p["item"] as? [String: Any],
               item["type"] as? String == "agentMessage", let text = item["text"] as? String {
                // Intermediate commentary must never be pasted as part of the rewrite.
                if item["phase"] as? String != "commentary" { finalText = text }
            }
            if method == "turn/completed" {
                let turn = p["turn"] as? [String: Any] ?? [:]
                guard turn["status"] as? String == "completed" else {
                    let error = turn["error"] as? [String: Any]
                    throw Failure.server(error?["message"] as? String ?? "The request was interrupted. Try again.")
                }
                let text = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw Failure.empty }
                return text
            }
        }
        throw Failure.disconnected
    }

    /// Starting a thread is local and can also verify isolation before account sign-in.
    static func startThread(in session: CodexSession, system: String, model: String, fast: Bool = false) async throws -> String {
        // Empty TOML tables merge with user configuration. Disable every inherited MCP server
        // explicitly, rather than assuming mcp_servers={} clears it. Plugins/hooks/apps and
        // built-in execution tools are separately disabled at process start.
        let config = try await session.request("config/read", ["includeLayers": false])
        let inherited = (config["config"] as? [String: Any])?["mcp_servers"] as? [String: Any] ?? [:]
        let overrides: [String: Any] = ["mcp_servers": Dictionary(uniqueKeysWithValues:
            inherited.keys.map { ($0, ["enabled": false]) }), "features.fast_mode": fast]
        var params: [String: Any] = [
            "ephemeral": true, "cwd": session.directory.path,
            "modelProvider": "openai", "sandbox": "read-only", "approvalPolicy": "on-request",
            "baseInstructions": "You are Verba's text processing engine. Follow the supplied instructions. Return only the requested text or JSON. Never execute commands, access files, browse, use tools, or perform actions. Action plans are data for Verba to validate and confirm.",
            "developerInstructions": system, "config": overrides,
        ]
        let chosen = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !chosen.isEmpty { params["model"] = chosen }
        // Explicitly override the dedicated profile so Standard cannot inherit Fast.
        params["serviceTier"] = fast ? "fast" : "default"
        let thread = try await session.request("thread/start", params)
        guard let sandbox = thread["sandbox"] as? [String: Any],
              sandbox["type"] as? String == "readOnly", sandbox["networkAccess"] as? Bool == false,
              thread["modelProvider"] as? String == "openai",
              let sources = thread["instructionSources"] as? [String], sources.isEmpty else {
            throw Failure.server("Codex could not isolate this request. Check its configuration and update Codex CLI before retrying.")
        }
        // app-server normalizes the requested Codex "fast" tier to "priority" in its reply.
        let tier = thread["serviceTier"] as? String
        let fastConfirmed = tier == "priority" || tier == "fast"
        if fast, !fastConfirmed {
            throw Failure.server("Fast mode was not enabled for this request. Choose Standard or update Codex CLI.")
        }
        if !fast, fastConfirmed {
            throw Failure.server("Codex did not apply Standard speed. Refresh the connection and retry.")
        }
        guard let threadID = (thread["thread"] as? [String: Any])?["id"] as? String else { throw Failure.disconnected }
        return threadID
    }

    private static func account(from raw: [String: Any]?) -> Account? {
        guard raw?["type"] as? String == "chatgpt" else { return nil }
        return Account(email: raw?["email"] as? String ?? "ChatGPT", plan: raw?["planType"] as? String ?? "")
    }

    private static func withSession<T>(timeout: TimeInterval,
                                      operation: (CodexSession) async throws -> T) async throws -> T {
        try Task.checkCancellation()
        guard let path = binaryPath else { throw Failure.notInstalled }
        let session = try CodexSession(path: path, timeout: timeout)
        defer { session.close() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            _ = try await session.request("initialize", ["clientInfo": ["name": "verba", "version": "1.0"]])
            try session.send(["method": "initialized"])
            return try await operation(session)
        } onCancel: { session.close(error: CancellationError()) }
    }
}

/// One sequential RPC conversation. The blocking pipe drains live on dedicated dispatch queues;
/// Swift tasks only await buffered messages. stderr is drained but never logged (it may be private).
final class CodexSession: @unchecked Sendable {
    let directory: URL
    private let process = Process()
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    private let lock = NSLock()
    private var closed = false
    private var requestID = 0
    private let continuation: AsyncThrowingStream<[String: Any], Error>.Continuation
    private var iterator: AsyncThrowingStream<[String: Any], Error>.Iterator
    private var buffered: [[String: Any]] = []
    private var stderrTail = Data()
    private var deadline: DispatchWorkItem?

    static let disabledFeatures = ["shell_tool", "unified_exec", "apply_patch_freeform", "code_mode",
        "code_mode_host", "code_mode_only", "js_repl", "apps", "connectors", "plugins", "remote_plugin",
        "hooks", "codex_hooks", "plugin_hooks", "browser_use", "computer_use", "image_generation",
        "imagegenext", "multi_agent", "multi_agent_v2", "collab", "memories", "memory_tool",
        "skill_search", "tool_search", "tool_suggest", "view_image", "goals", "sleep_tool"]

    init(path: String, timeout: TimeInterval, environment: [String: String]? = nil,
         home: URL = CodexClient.homeDirectory) throws {
        let stream = AsyncThrowingStream<[String: Any], Error>.makeStream()
        continuation = stream.continuation
        iterator = stream.stream.makeAsyncIterator()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("verba-codex-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        do {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        process.executableURL = URL(fileURLWithPath: path)
        process.currentDirectoryURL = directory
        var args = ["app-server", "--listen", "stdio://"]
        let overrides = ["model_provider=\"openai\"", "forced_login_method=\"chatgpt\"",
            "sandbox_mode=\"read-only\"", "approval_policy=\"on-request\"", "web_search=\"disabled\"",
            "project_doc_max_bytes=0", "skills.include_instructions=false", "skills.bundled.enabled=false",
            "features.skip_host_skill_discovery=true", "include_apps_instructions=false",
            "include_collaboration_mode_instructions=false", "notify=[]",
            "tools.experimental_request_user_input.enabled=false", "tools.update_plan.enabled=false"]
            + Self.disabledFeatures.map { "features.\($0)=false" }
        for value in overrides { args += ["-c", value] }
        process.arguments = args
        var env = environment ?? ProcessInfo.processInfo.environment
        // An inherited API key must never turn a subscription backend into a metered API call.
        env.removeValue(forKey: "OPENAI_API_KEY")
        env.removeValue(forKey: "CODEX_API_KEY")
        env["CODEX_HOME"] = home.path
        env.removeValue(forKey: "CODEX_SQLITE_HOME")
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        DispatchQueue(label: "verba.codex.stdout").async { [self] in drain() }
        DispatchQueue(label: "verba.codex.stderr").async { [self] in
            while true {
                let data = errors.fileHandleForReading.availableData
                if data.isEmpty { break }
                lock.lock()
                stderrTail.append(data)
                if stderrTail.count > 2048 { stderrTail = Data(stderrTail.suffix(2048)) }
                lock.unlock()
            }
        }
        let deadline = DispatchWorkItem { [weak self] in self?.close(error: CodexClient.Failure.timedOut) }
        self.deadline = deadline
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
    }

    func request(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        requestID += 1
        let id = requestID
        try send(["id": id, "method": method, "params": params])
        while let message = try await iterator.next() {
            try Task.checkCancellation()
            try rejectServerRequest(message)
            if message["id"] as? Int == id {
                if let error = message["error"] as? [String: Any] {
                    throw CodexClient.Failure.server(error["message"] as? String ?? "Request failed.")
                }
                return message["result"] as? [String: Any] ?? [:]
            }
            buffered.append(message)
        }
        try Task.checkCancellation()
        throw CodexClient.Failure.disconnected
    }

    func nextEvent() async throws -> [String: Any]? {
        try Task.checkCancellation()
        let event: [String: Any]?
        if !buffered.isEmpty { event = buffered.removeFirst() }
        else { event = try await iterator.next() }
        try Task.checkCancellation()
        if let event { try rejectServerRequest(event) }
        return event
    }

    private func rejectServerRequest(_ message: [String: Any]) throws {
        guard message["id"] != nil, message["method"] != nil else { return }
        // Fail closed for every permission, command, file-write, elicitation or dynamic-tool request.
        try? send(["id": message["id"]!, "error": ["code": -32601, "message": "Verba does not expose tools to this session."]])
        close(error: CodexClient.Failure.toolAttempt)
        throw CodexClient.Failure.toolAttempt
    }

    func send(_ message: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(0x0a)
        lock.lock(); defer { lock.unlock() }
        guard !closed else { throw CodexClient.Failure.disconnected }
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    private func drain() {
        var buffer = Data()
        while true {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            guard buffer.count < 16 * 1024 * 1024 else {
                close(error: CodexClient.Failure.server("The response exceeded the supported size.")); return
            }
            while let end = buffer.firstIndex(of: 0x0a) {
                let line = buffer.prefix(upTo: end)
                buffer.removeSubrange(...end)
                guard !line.isEmpty else { continue }
                guard let value = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                    close(error: CodexClient.Failure.server("Invalid app-server response. Update Codex CLI and retry.")); return
                }
                continuation.yield(value)
            }
        }
        process.waitUntilExit()
        lock.lock()
        let detail = String(data: stderrTail, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let wasClosed = closed
        lock.unlock()
        if !wasClosed, process.terminationStatus != 0 {
            continuation.finish(throwing: CodexClient.Failure.server(detail.isEmpty
                ? "App server exited (\(process.terminationStatus)). Update Codex CLI and retry."
                : detail))
        } else { continuation.finish() }
    }

    func close(error: Error? = nil) {
        lock.lock()
        guard !closed else { lock.unlock(); return }
        closed = true
        deadline?.cancel()
        if let error { continuation.finish(throwing: error) } else { continuation.finish() }
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        lock.unlock()
        // Reap the child before deleting its private working directory. A stuck child gets killed.
        DispatchQueue.global().async { [self] in
            let limit = Date().addingTimeInterval(2)
            while process.isRunning && Date() < limit { Thread.sleep(forTimeInterval: 0.02) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
