import Foundation

/// Installs (or removes) Canopy 2's own Claude Code Stop hook, which lets you
/// reply to Claude from the notch when it finishes a turn.
///
/// Writes two small scripts to ~/Library/Application Support/Canopy2/ and adds
/// one Stop entry to ~/.claude/settings.json (merged in, everything else kept;
/// a backup is saved first). Claude Code reads hooks when a session starts.
enum ClaudeHookInstaller {
    static let folder = NSHomeDirectory() + "/Library/Application Support/Canopy2"
    static let hookPath = folder + "/canopy2-hook"
    private static let scriptPath = folder + "/canopy2-hook.py"
    private static let settingsPath = NSHomeDirectory() + "/.claude/settings.json"
    private static var command: String { "\"\(hookPath)\"" }

    static var isInstalled: Bool {
        guard let settings = readSettings(),
              let stop = (settings["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]] else { return false }
        return stop.contains(where: isOurs)
    }

    @discardableResult
    static func install() -> Bool {
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try shellScript.write(toFile: hookPath, atomically: true, encoding: .utf8)
            try pythonScript.write(toFile: scriptPath, atomically: true, encoding: .utf8)
            chmod(hookPath, 0o755)
            chmod(scriptPath, 0o755)
        } catch {
            NSLog("Canopy2 claude: couldn't write the hook: %@", error.localizedDescription)
            return false
        }
        guard !isInstalled else { return true }
        var settings = readSettings() ?? [:]
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        var stop = hooks["Stop"] as? [[String: Any]] ?? []
        stop.append(["hooks": [["type": "command", "command": command, "timeout": 120]]])
        hooks["Stop"] = stop
        settings["hooks"] = hooks
        return writeSettings(settings)
    }

    @discardableResult
    static func uninstall() -> Bool {
        guard var settings = readSettings(), var hooks = settings["hooks"] as? [String: Any],
              let stop = hooks["Stop"] as? [[String: Any]] else { return true }
        let kept = stop.filter { !isOurs($0) }
        guard kept.count != stop.count else { return true }
        hooks["Stop"] = kept.isEmpty ? nil : kept
        settings["hooks"] = hooks
        return writeSettings(settings)
    }

    private static func isOurs(_ group: [String: Any]) -> Bool {
        (group["hooks"] as? [[String: Any]] ?? []).contains {
            ($0["command"] as? String)?.contains("Canopy2/canopy2-hook") == true
        }
    }

    private static func readSettings() -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: settingsPath) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func writeSettings(_ settings: [String: Any]) -> Bool {
        let manager = FileManager.default
        try? manager.createDirectory(atPath: (settingsPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        // Keep the original once, before Canopy 2 first touches it.
        let backup = settingsPath + ".canopy2-backup"
        if manager.fileExists(atPath: settingsPath), !manager.fileExists(atPath: backup) {
            try? manager.copyItem(atPath: settingsPath, toPath: backup)
        }
        guard let data = try? JSONSerialization.data(
            withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ) else { return false }
        do {
            try data.write(to: URL(fileURLWithPath: settingsPath), options: .atomic)
            return true
        } catch {
            NSLog("Canopy2 claude: couldn't update Claude's settings: %@", error.localizedDescription)
            return false
        }
    }

    private static let shellScript = """
        #!/bin/sh
        # Canopy 2: reply to Claude from the notch when it finishes. Prints nothing
        # unless you send a reply; always exits 0, so it never breaks Claude Code.
        if xcode-select -p >/dev/null 2>&1; then
            /usr/bin/python3 "$(dirname "$0")/canopy2-hook.py" 2>/dev/null
        fi
        exit 0

        """

    private static let pythonScript = """
        #!/usr/bin/python3
        # Canopy 2 Stop hook. Sends Claude's finished turn to Canopy 2 and waits for
        # your reply in the notch. With a reply, Claude carries on with it
        # ({"decision": "block", "reason": reply}); otherwise it prints nothing.
        import json, os, socket, sys

        def main():
            try:
                payload = json.loads(sys.stdin.read() or "{}")
            except Exception:
                return
            if payload.get("hook_event_name") != "Stop":
                return
            payload["canopy_kind"] = "stop_reply"
            payload.setdefault("bundle_id", os.environ.get("__CFBundleIdentifier", ""))
            payload["entrypoint"] = os.environ.get("CLAUDE_CODE_ENTRYPOINT", "")
            path = os.path.expanduser("~/Library/Application Support/Canopy2/claude.sock")
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.settimeout(115)
                s.connect(path)
                s.sendall((json.dumps(payload) + "\\n").encode())
                data = b""
                while b"\\n" not in data:
                    chunk = s.recv(65536)
                    if not chunk:
                        break
                    data += chunk
                s.close()
                reply = json.loads(data.decode().strip() or "{}").get("reply", "")
            except Exception:
                return
            if isinstance(reply, str) and reply.strip():
                sys.stdout.write(json.dumps({"decision": "block", "reason": reply.strip()}) + "\\n")

        try:
            main()
        except Exception:
            pass
        sys.exit(0)

        """
}
