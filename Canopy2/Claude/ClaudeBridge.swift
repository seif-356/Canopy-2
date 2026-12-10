import AppKit
import Foundation

/// A Claude permission request waiting for an answer in the notch.
struct ClaudeRequest: Identifiable, Equatable {
    let id = UUID()
    /// Tool Claude wants to use ("Bash", "Edit", an MCP tool…).
    let tool: String
    /// What it would do: the command, the file, or the input in short.
    let preview: String
    /// Folder the session works in (last path component).
    let project: String
    let received = Date()

    static func == (lhs: ClaudeRequest, rhs: ClaudeRequest) -> Bool { lhs.id == rhs.id }
}

/// Something Claude reported that only needs a banner.
enum ClaudeEvent {
    case notification(message: String, project: String)
    case finished(project: String)
}

/// Shows Claude Code's permission requests and notifications in the notch.
///
/// It listens on the Unix socket that the Claude Code hook relay installed by
/// Coucou (`~/Library/Application Support/NotchBuddy/nb-hook`) talks to. The
/// relay sends one JSON line per hook event. For a PermissionRequest it waits
/// for one JSON line back, `{"permissionDecision":"allow"|"always"|"deny"}`, and
/// turns it into Claude Code's answer; with no answer (or the socket closed) it
/// prints nothing and Claude asks in its own window as usual. Nothing is ever
/// allowed without a click. Every other event is fire-and-forget.
///
/// If Coucou itself is running and owns the socket, Canopy 2 leaves it alone.
@MainActor
final class ClaudeBridge: ObservableObject {
    enum Decision: String {
        case allow
        case always
        case deny
    }

    @Published private(set) var pending: [ClaudeRequest] = []
    @Published private(set) var status = "Off"

    /// A request arrived (the notch should show it).
    var onRequest: (() -> Void)?
    /// The last request was answered or withdrawn.
    var onQueueEmpty: (() -> Void)?
    /// A notification or "finished" event (banner).
    var onEvent: ((ClaudeEvent) -> Void)?

    static let socketPath = NSHomeDirectory() + "/Library/Application Support/NotchBuddy/nb.sock"
    /// Answer well before the relay (118 s) and Claude Code (120 s) give up.
    private static let answerWindow: TimeInterval = 110

    private var listenFD: Int32 = -1
    private var connections: [UUID: Connection] = [:]

    /// One relay connection waiting for an answer.
    private final class Connection {
        let fd: Int32
        let watcher: DispatchSourceRead
        var isClosed = false

        init(fd: Int32, watcher: DispatchSourceRead) {
            self.fd = fd
            self.watcher = watcher
        }
    }

    func update(enabled: Bool) {
        enabled ? start() : stop()
    }

    private func start() {
        guard listenFD < 0 else { return }
        let path = Self.socketPath
        let folder = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        guard FileManager.default.fileExists(atPath: Self.hookPath) else {
            status = "Claude's notch hook isn't installed (it comes with Coucou)"
            return
        }
        if Self.someoneIsListening(at: path) {
            status = "Coucou is running and showing Claude's requests"
            return
        }
        unlink(path)
        guard let fd = Self.makeListener(path: path) else {
            status = "Couldn't open the socket for Claude"
            return
        }
        listenFD = fd
        status = "Waiting for Claude"
        NSLog("Canopy2 claude: listening at %@", path)
        let thread = Thread { [weak self] in
            Self.acceptLoop(fd: fd) { client in
                // Classify off the main thread, so hook events never wait on the UI.
                Self.handle(client: client) { message in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self?.receive(message, fd: client) }
                    }
                }
            }
        }
        thread.name = "Canopy2 Claude socket"
        thread.start()
    }

    private func stop() {
        for id in connections.keys { finish(id, answer: nil) }
        if listenFD >= 0 {
            shutdown(listenFD, SHUT_RDWR) // wakes the accept thread
            close(listenFD)
            listenFD = -1
            unlink(Self.socketPath)
        }
        status = "Off"
    }

    // MARK: - Answers

    func answer(_ request: ClaudeRequest, _ decision: Decision) {
        finish(request.id, answer: decision)
    }

    private func finish(_ id: UUID, answer: Decision?) {
        if let connection = connections.removeValue(forKey: id), !connection.isClosed {
            connection.isClosed = true
            connection.watcher.cancel()
            if let answer {
                let line = "{\"permissionDecision\":\"\(answer.rawValue)\"}\n"
                _ = line.withCString { send(connection.fd, $0, strlen($0), 0) }
            }
            close(connection.fd)
        }
        let wasPending = !pending.isEmpty
        pending.removeAll { $0.id == id }
        if wasPending && pending.isEmpty { onQueueEmpty?() }
    }

    // MARK: - Incoming

    enum Message {
        case permission(ClaudeRequest)
        case event(ClaudeEvent)
        case ignored
    }

    private func receive(_ message: Message, fd: Int32) {
        switch message {
        case .permission(let request):
            guard Prefs.bool(Prefs.claudeRequests) else {
                close(fd) // no answer: Claude asks in its own window
                return
            }
            // If Claude stops waiting (answered in its own window, or gave up), the
            // relay closes its end: drop the card.
            let watcher = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            let id = request.id
            watcher.setEventHandler { [weak self] in
                var byte: UInt8 = 0
                if recv(fd, &byte, 1, Int32(MSG_PEEK | MSG_DONTWAIT)) <= 0 {
                    MainActor.assumeIsolated { self?.finish(id, answer: nil) }
                }
            }
            connections[id] = Connection(fd: fd, watcher: watcher)
            watcher.resume()
            pending.append(request)
            onRequest?()
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.answerWindow))
                self?.finish(id, answer: nil)
            }
        case .event(let event):
            close(fd)
            onEvent?(event)
        case .ignored:
            close(fd)
        }
    }

    // MARK: - Socket plumbing (off the main thread)

    static var hookPath: String {
        NSHomeDirectory() + "/Library/Application Support/NotchBuddy/nb-hook"
    }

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
        guard bound == 0, listen(fd, 32) == 0 else {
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

    /// Reads the relay's one JSON line (briefly) and sorts it.
    nonisolated private static func handle(client: Int32, deliver: @escaping @Sendable (Message) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 8192)
            while data.count < 2_000_000 {
                let count = recv(client, &buffer, buffer.count, 0)
                if count <= 0 { break }
                data.append(buffer, count: count)
                if buffer[0..<count].contains(UInt8(ascii: "\n")) { break }
            }
            deliver(message(from: data))
        }
    }

    nonisolated static func message(from data: Data) -> Message {
        guard let line = data.split(separator: UInt8(ascii: "\n")).first,
              let payload = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else {
            return .ignored
        }
        let kind = payload["coucou_kind"] as? String ?? ""
        let event = payload["hook_event_name"] as? String ?? ""
        let project = ((payload["cwd"] as? String) ?? "").split(separator: "/").last.map(String.init) ?? ""
        // AskUserQuestion and the status line aren't handled here: no answer, so
        // Claude asks in its own window.
        if !kind.isEmpty { return .ignored }
        switch event {
        case "PermissionRequest":
            let tool = payload["tool_name"] as? String ?? "a tool"
            return .permission(ClaudeRequest(
                tool: displayName(of: tool),
                preview: preview(tool: tool, input: payload["tool_input"] as? [String: Any] ?? [:]),
                project: project
            ))
        case "Notification":
            let message = payload["message"] as? String ?? "Claude needs your attention"
            // Permission prompts are already shown as cards.
            if message.localizedCaseInsensitiveContains("permission") { return .ignored }
            return .event(.notification(message: message, project: project))
        case "Stop":
            return .event(.finished(project: project))
        default:
            return .ignored
        }
    }

    /// "mcp__github__create_issue" → "github: create_issue".
    nonisolated private static func displayName(of tool: String) -> String {
        guard tool.hasPrefix("mcp__") else { return tool }
        let parts = tool.dropFirst(5).components(separatedBy: "__")
        return parts.count >= 2 ? "\(parts[0]): \(parts[1...].joined(separator: " "))" : tool
    }

    nonisolated private static func preview(tool: String, input: [String: Any]) -> String {
        for key in ["command", "file_path", "path", "url", "pattern", "query", "prompt", "description"] {
            if let value = input[key] as? String, !value.isEmpty { return value }
        }
        guard !input.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    /// The Claude app's icon, for the card and banners.
    static var claudeIcon: NSImage? {
        AppIcons.icon(for: "com.anthropic.claudefordesktop")
    }
}
