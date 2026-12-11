import AppKit
import Combine
import Foundation

/// A Claude permission request.
struct ClaudeRequest: Equatable {
    /// Tool Claude wants to use ("Bash", "Edit", an MCP tool…).
    let tool: String
    /// What it would do: the command, the file, or the input in short.
    let preview: String
}

/// One of Claude's multiple-choice questions (AskUserQuestion).
struct ClaudeQuestion: Equatable, Identifiable {
    struct Option: Equatable, Identifiable {
        let label: String
        let detail: String
        var id: String { label }
    }

    let text: String
    let header: String
    let options: [Option]
    let allowsMany: Bool
    var id: String { text }
}

/// Something in the notch that waits for you.
struct ClaudeCard: Identifiable, Equatable {
    enum Kind: Equatable {
        case permission(ClaudeRequest)
        case questions([ClaudeQuestion])
        /// Claude finished its turn: what it said, so you can reply.
        case finished(message: String)
    }

    let id = UUID()
    let kind: Kind
    /// Folder the session works in (last path component).
    let project: String
    /// App the session runs in (Terminal, iTerm, the Claude app…), if known.
    let hostBundle: String?

    static func == (lhs: ClaudeCard, rhs: ClaudeCard) -> Bool { lhs.id == rhs.id }
}

/// A Claude session that is working right now.
struct ClaudeWork: Equatable {
    var project: String
    /// What it's doing ("Editing NotchModel.swift"), if a tool is running.
    var action: String
    var since: Date
    var lastEvent: Date
}

/// Brings Claude Code into the notch: permission requests (Allow / Deny),
/// Claude's questions (pick an answer), a reply box when Claude finishes, and a
/// small "Claude is working" mark while a session runs.
///
/// Two sockets:
/// - `~/Library/Application Support/NotchBuddy/nb.sock`, which the hook relay
///   installed by Coucou talks to on every hook event. Permission requests and
///   questions wait for one JSON line back; everything else is fire-and-forget.
///   Left alone if Coucou itself is running.
/// - `~/Library/Application Support/Canopy2/claude.sock`, for Canopy 2's own Stop
///   hook (`ClaudeHookInstaller`), which waits for your reply.
///
/// Nothing is ever allowed or sent without a click. With no answer the
/// connection closes and Claude carries on in its own window as usual.
@MainActor
final class ClaudeBridge: ObservableObject {
    enum Decision: String {
        case allow
        case always
        case deny
    }

    @Published private(set) var cards: [ClaudeCard] = []
    @Published private(set) var working: [String: ClaudeWork] = [:]
    @Published private(set) var status = "Off"

    /// A card arrived (the notch should show it).
    var onCard: (() -> Void)?
    /// The last card was answered or withdrawn.
    var onQueueEmpty: (() -> Void)?

    static let relaySocket = NSHomeDirectory() + "/Library/Application Support/NotchBuddy/nb.sock"
    static let relayHook = NSHomeDirectory() + "/Library/Application Support/NotchBuddy/nb-hook"
    static let ownSocket = NSHomeDirectory() + "/Library/Application Support/Canopy2/claude.sock"

    /// How long a card waits. The relay gives up after 118 s, Claude Code's
    /// permission hook after 120 s, and our Stop hook after 120 s.
    private static let permissionWindow: TimeInterval = 110
    /// A finished-turn card holds Claude's session, so it waits less.
    private static let replyWindow: TimeInterval = 80

    private var listeners: [String: Int32] = [:]
    private var connections: [UUID: Connection] = [:]
    private var pruneTimer: Timer?
    private var activationObserver: NSObjectProtocol?

    private final class Connection {
        let fd: Int32
        let watcher: DispatchSourceRead
        init(fd: Int32, watcher: DispatchSourceRead) {
            self.fd = fd
            self.watcher = watcher
        }
    }

    func update(enabled: Bool) {
        enabled ? start() : stop()
    }

    private func start() {
        guard listeners.isEmpty else { return }
        var notes: [String] = []
        if FileManager.default.fileExists(atPath: Self.relayHook) {
            if Self.someoneIsListening(at: Self.relaySocket) {
                notes.append("Coucou is running and showing Claude's requests")
            } else if listen(at: Self.relaySocket) {
                notes.append("Waiting for Claude")
            }
        } else {
            notes.append("Claude's permission hook isn't installed (it comes with Coucou)")
        }
        if !Self.someoneIsListening(at: Self.ownSocket) {
            _ = listen(at: Self.ownSocket)
        }
        status = notes.joined(separator: " · ")

        pruneTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pruneWorking() }
        }
        // Switching to the app a waiting card's session runs in: answer it there.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let bundle = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { self?.hostActivated(bundle) }
        }
    }

    private func stop() {
        for id in connections.keys { finish(id, reply: nil) }
        for (path, fd) in listeners {
            shutdown(fd, SHUT_RDWR) // wakes the accept thread
            close(fd)
            unlink(path)
        }
        listeners = [:]
        working = [:]
        pruneTimer?.invalidate()
        pruneTimer = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        status = "Off"
    }

    private func listen(at path: String) -> Bool {
        let folder = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        unlink(path)
        guard let fd = Self.makeListener(path: path) else {
            NSLog("Canopy2 claude: couldn't listen at %@", path)
            return false
        }
        listeners[path] = fd
        NSLog("Canopy2 claude: listening at %@", path)
        let thread = Thread { [weak self] in
            Self.acceptLoop(fd: fd) { client in
                // Read and sort off the main thread, so hook events never wait on the UI.
                Self.read(client: client) { message in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.receive(message, fd: client) }
                    }
                }
            }
        }
        thread.name = "Canopy2 Claude socket"
        thread.start()
        return true
    }

    // MARK: - Answers (only ever from a click)

    func answer(_ card: ClaudeCard, _ decision: Decision) {
        finish(card.id, reply: "{\"permissionDecision\":\"\(decision.rawValue)\"}")
    }

    /// `answers`: question text → chosen label(s), several joined with ", ".
    func answer(_ card: ClaudeCard, answers: [String: String]) {
        let object: [String: Any] = ["permissionDecision": "answer", "answers": answers]
        finish(card.id, reply: Self.jsonLine(object))
    }

    func reply(_ card: ClaudeCard, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        finish(card.id, reply: Self.jsonLine(["reply": trimmed]))
    }

    /// Let Claude carry on in its own window.
    func dismiss(_ card: ClaudeCard) {
        finish(card.id, reply: nil)
    }

    private func finish(_ id: UUID, reply: String?) {
        if let connection = connections.removeValue(forKey: id) {
            connection.watcher.cancel()
            if let reply {
                let line = reply + "\n"
                _ = line.withCString { send(connection.fd, $0, strlen($0), 0) }
            }
            close(connection.fd)
        }
        let hadCards = !cards.isEmpty
        cards.removeAll { $0.id == id }
        if hadCards && cards.isEmpty { onQueueEmpty?() }
    }

    private func hostActivated(_ bundle: String?) {
        guard let bundle else { return }
        for card in cards where card.hostBundle == bundle {
            switch card.kind {
            case .finished, .questions: finish(card.id, reply: nil)
            case .permission: break
            }
        }
    }

    // MARK: - Incoming

    enum Message {
        case card(ClaudeCard)
        case activity(session: String, project: String, event: String, action: String)
        case ignored
    }

    private func receive(_ message: Message, fd: Int32) {
        switch message {
        case .card(let card):
            guard wants(card) else {
                close(fd) // no answer: Claude asks in its own window
                return
            }
            let watcher = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            let id = card.id
            // If Claude stops waiting, the hook closes its end: drop the card.
            watcher.setEventHandler { [weak self] in
                var byte: UInt8 = 0
                if recv(fd, &byte, 1, Int32(MSG_PEEK | MSG_DONTWAIT)) <= 0 {
                    MainActor.assumeIsolated { self?.finish(id, reply: nil) }
                }
            }
            connections[id] = Connection(fd: fd, watcher: watcher)
            watcher.resume()
            cards.append(card)
            if case .finished = card.kind {
                markIdle(project: card.project)
            }
            onCard?()
            let window: TimeInterval
            if case .finished = card.kind { window = Self.replyWindow } else { window = Self.permissionWindow }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(window))
                self?.finish(id, reply: nil)
            }
        case .activity(let session, let project, let event, let action):
            close(fd)
            track(session: session, project: project, event: event, action: action)
        case .ignored:
            close(fd)
        }
    }

    /// Whether to show a card, or let Claude ask in its own window.
    private func wants(_ card: ClaudeCard) -> Bool {
        switch card.kind {
        case .permission:
            return Prefs.bool(Prefs.claudeRequests)
        case .questions, .finished:
            guard Prefs.bool(Prefs.claudeRequests) else { return false }
            if case .finished = card.kind, !Prefs.bool(Prefs.claudeFinished) { return false }
            // You're already looking at that session: answer there, don't hold it.
            if let host = card.hostBundle, host == NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
                return false
            }
            return true
        }
    }

    // MARK: - Working indicator

    private func track(session: String, project: String, event: String, action: String) {
        let key = session.isEmpty ? project : session
        let now = Date()
        switch event {
        case "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "SubagentStart", "SubagentStop":
            var work = working[key] ?? ClaudeWork(project: project, action: "", since: now, lastEvent: now)
            work.lastEvent = now
            if event == "PreToolUse" { work.action = action }
            if event == "UserPromptSubmit" { work.action = "Thinking…"; work.since = now }
            working[key] = work
        case "Stop", "StopFailure", "SessionEnd":
            working[key] = nil
        default:
            break
        }
    }

    private func markIdle(project: String) {
        for (key, work) in working where work.project == project { working[key] = nil }
    }

    /// Sessions can be killed without a Stop: forget ones that went quiet.
    private func pruneWorking() {
        let cutoff = Date().addingTimeInterval(-120)
        let stale = working.filter { $0.value.lastEvent < cutoff }.map(\.key)
        for key in stale { working[key] = nil }
    }

    // MARK: - Parsing (any thread)

    nonisolated static func message(from data: Data) -> Message {
        guard let line = data.split(separator: UInt8(ascii: "\n")).first,
              let payload = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else {
            return .ignored
        }
        let kind = payload["coucou_kind"] as? String ?? ""
        let ownKind = payload["canopy_kind"] as? String ?? ""
        let event = payload["hook_event_name"] as? String ?? ""
        let project = ((payload["session_root"] as? String) ?? (payload["cwd"] as? String) ?? "")
            .split(separator: "/").last.map(String.init) ?? ""
        let host = hostBundle(payload)
        let input = payload["tool_input"] as? [String: Any] ?? [:]
        let tool = payload["tool_name"] as? String ?? ""

        if ownKind == "stop_reply" {
            let message = (payload["last_assistant_message"] as? String) ?? ""
            return .card(ClaudeCard(kind: .finished(message: message), project: project, hostBundle: host))
        }
        if kind == "ask_user_question" {
            let questions = parseQuestions(input)
            guard !questions.isEmpty else { return .ignored }
            return .card(ClaudeCard(kind: .questions(questions), project: project, hostBundle: host))
        }
        if !kind.isEmpty { return .ignored } // status line etc.

        switch event {
        case "PermissionRequest":
            // The relay never approves these from a hook (plan approval, secret
            // files) and AskUserQuestion gets its own card: let Claude ask itself.
            if ["ExitPlanMode", "AskUserQuestion"].contains(tool) || touchesSecrets(tool: tool, input: input) {
                return .ignored
            }
            return .card(ClaudeCard(
                kind: .permission(ClaudeRequest(tool: displayName(of: tool), preview: preview(input))),
                project: project, hostBundle: host
            ))
        case "Stop":
            // Our own Stop hook sends the finished card; the relay's copy only
            // ends the "working" mark.
            return .activity(session: payload["session_id"] as? String ?? "", project: project, event: event, action: "")
        default:
            return .activity(
                session: payload["session_id"] as? String ?? "", project: project, event: event,
                action: event == "PreToolUse" ? actionText(tool: tool, input: input) : ""
            )
        }
    }

    nonisolated private static func hostBundle(_ payload: [String: Any]) -> String? {
        if let bundle = payload["bundle_id"] as? String, !bundle.isEmpty { return bundle }
        if (payload["coucou_agent"] as? String) == "claude-desktop" || (payload["entrypoint"] as? String) == "claude-desktop" {
            return "com.anthropic.claudefordesktop"
        }
        return nil
    }

    nonisolated private static func parseQuestions(_ input: [String: Any]) -> [ClaudeQuestion] {
        (input["questions"] as? [[String: Any]] ?? []).compactMap { item in
            guard let text = item["question"] as? String else { return nil }
            let options = (item["options"] as? [[String: Any]] ?? []).compactMap { option -> ClaudeQuestion.Option? in
                guard let label = option["label"] as? String else { return nil }
                return ClaudeQuestion.Option(label: label, detail: option["description"] as? String ?? "")
            }
            guard !options.isEmpty else { return nil }
            return ClaudeQuestion(
                text: text, header: item["header"] as? String ?? "",
                options: options, allowsMany: item["multiSelect"] as? Bool ?? false
            )
        }
    }

    /// Same rule as the relay: a hook never approves reading secrets.
    nonisolated private static func touchesSecrets(tool: String, input: [String: Any]) -> Bool {
        guard ["Read", "Bash", "Grep", "Glob"].contains(tool) else { return false }
        let target = String(describing: input["file_path"] ?? input["path"] ?? input["command"] ?? input["pattern"] ?? "").lowercased()
        return [".env", "secret", "credential", "password", ".pem", ".key", "private_key", "api_key", "keychain", ".netrc", ".pgpass"]
            .contains { target.contains($0) }
    }

    /// "mcp__github__create_issue" → "github: create_issue".
    nonisolated private static func displayName(of tool: String) -> String {
        guard tool.hasPrefix("mcp__") else { return tool.isEmpty ? "a tool" : tool }
        let parts = tool.dropFirst(5).components(separatedBy: "__")
        return parts.count >= 2 ? "\(parts[0]): \(parts[1...].joined(separator: " "))" : tool
    }

    nonisolated private static func preview(_ input: [String: Any]) -> String {
        for key in ["command", "file_path", "path", "url", "pattern", "query", "prompt", "description"] {
            if let value = input[key] as? String, !value.isEmpty { return value }
        }
        guard !input.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    /// "Editing NotchModel.swift", "Running swift build", …
    nonisolated private static func actionText(tool: String, input: [String: Any]) -> String {
        let file = ((input["file_path"] as? String) ?? (input["path"] as? String)).map { ($0 as NSString).lastPathComponent }
        switch tool {
        case "Edit", "MultiEdit": return "Editing \(file ?? "a file")"
        case "Write": return "Writing \(file ?? "a file")"
        case "Read": return "Reading \(file ?? "a file")"
        case "Bash":
            let command = (input["description"] as? String) ?? (input["command"] as? String) ?? ""
            return command.isEmpty ? "Running a command" : command
        case "Grep", "Glob": return "Searching"
        case "WebFetch", "WebSearch": return "Looking on the web"
        case "Task", "Agent": return "Working with a helper"
        case "TodoWrite": return "Planning"
        default: return displayName(of: tool)
        }
    }

    nonisolated private static func jsonLine(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    // MARK: - Socket plumbing (off the main thread)

    nonisolated private static func someoneIsListening(at path: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard var address = socketAddress(path) else { return false }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return result == 0
    }

    nonisolated private static func socketAddress(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
        }
        return address
    }

    nonisolated private static func makeListener(path: String) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var address = socketAddress(path) else { return nil }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, Darwin.listen(fd, 32) == 0 else {
            close(fd)
            return nil
        }
        chmod(path, 0o600)
        return fd
    }

    nonisolated private static func acceptLoop(fd: Int32, handler: (Int32) -> Void) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return // listener closed
            }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            handler(client)
        }
    }

    /// Reads the hook's one JSON line (briefly) and sorts it.
    nonisolated private static func read(client: Int32, deliver: @escaping @Sendable (Message) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 16384)
            while data.count < 4_000_000 {
                let count = recv(client, &buffer, buffer.count, 0)
                if count <= 0 { break }
                data.append(buffer, count: count)
                if buffer[0..<count].contains(UInt8(ascii: "\n")) { break }
            }
            deliver(message(from: data))
        }
    }

    /// The Claude app's icon, for the cards.
    static var claudeIcon: NSImage? {
        AppIcons.icon(for: "com.anthropic.claudefordesktop")
    }
}
