import SwiftUI

/// The notch's card for a Claude permission request: what Claude wants to do,
/// and Deny / Always allow / Allow.
struct ClaudePermissionView: View {
    @ObservedObject var bridge: ClaudeBridge
    /// The buttons ignore clicks for a moment after a card appears, so a click
    /// meant for whatever was under the notch can't approve anything.
    @State private var armed = false

    var body: some View {
        if let request = bridge.pending.first {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 9) {
                    if let icon = ClaudeBridge.claudeIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 26, height: 26)
                    } else {
                        Image(systemName: "sparkle")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color.orange)
                            .frame(width: 26, height: 26)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Claude wants to use \(request.tool)")
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(subtitle(for: request))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if !request.preview.isEmpty {
                    Text(request.preview)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .lineLimit(3)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.08)))
                }
                HStack(spacing: 8) {
                    CardButton(title: "Deny", fill: Color.white.opacity(0.1)) {
                        bridge.answer(request, .deny)
                    }
                    CardButton(title: "Always allow", fill: Color.white.opacity(0.1)) {
                        bridge.answer(request, .always)
                    }
                    CardButton(title: "Allow", fill: Color(red: 0.85, green: 0.47, blue: 0.34)) {
                        bridge.answer(request, .allow)
                    }
                }
                .disabled(!armed)
                .opacity(armed ? 1 : 0.45)
                .animation(.easeOut(duration: 0.2), value: armed)
            }
            .padding(.top, 2)
            .id(request.id)
            .transition(.opacity)
            .task(id: request.id) {
                armed = false
                try? await Task.sleep(for: .milliseconds(700))
                if !Task.isCancelled { armed = true }
            }
        } else {
            Text("No requests from Claude")
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func subtitle(for request: ClaudeRequest) -> String {
        var parts: [String] = []
        if !request.project.isEmpty { parts.append(request.project) }
        if bridge.pending.count > 1 { parts.append("\(bridge.pending.count - 1) more waiting") }
        return parts.isEmpty ? "Claude Code" : parts.joined(separator: " · ")
    }
}

private struct CardButton: View {
    let title: String
    let fill: Color
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(Capsule().fill(fill.opacity(isHovering ? 1 : 0.85)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
