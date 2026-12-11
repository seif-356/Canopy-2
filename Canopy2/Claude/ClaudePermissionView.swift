import SwiftUI

/// The notch's Claude page: the card waiting for you (a permission request, a
/// question, or Claude's finished turn with a reply box), or what Claude is
/// working on right now.
struct ClaudePermissionView: View {
    @ObservedObject var bridge: ClaudeBridge
    /// Lets the notch take typing (it normally never becomes key).
    let onNeedsKeyboard: () -> Void

    var body: some View {
        if let card = bridge.cards.first {
            ClaudeCardView(bridge: bridge, card: card, waiting: bridge.cards.count - 1, onNeedsKeyboard: onNeedsKeyboard)
                .id(card.id)
                .transition(.opacity)
        } else if !bridge.working.isEmpty {
            ClaudeWorkingList(working: bridge.working)
        } else {
            VStack(spacing: 6) {
                ClaudeMark(size: 22, isActive: false)
                Text("Claude is idle")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct ClaudeCardView: View {
    @ObservedObject var bridge: ClaudeBridge
    let card: ClaudeCard
    let waiting: Int
    let onNeedsKeyboard: () -> Void

    /// Buttons ignore clicks for a moment after a card appears, so a click meant
    /// for whatever was under the notch can't approve or send anything.
    @State private var armed = false
    @State private var replyText = ""
    @State private var picks: [String: Set<String>] = [:]
    @FocusState private var replyFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            switch card.kind {
            case .permission(let request):
                permission(request)
            case .questions(let questions):
                questionsView(questions)
            case .finished(let message):
                finished(message)
            }
        }
        .padding(.top, 2)
        .task(id: card.id) {
            armed = false
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { armed = true }
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            ClaudeMark(size: 24, isActive: false)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var title: String {
        switch card.kind {
        case .permission(let request): "Claude wants to use \(request.tool)"
        case .questions(let questions): questions.count == 1 ? "Claude has a question" : "Claude has \(questions.count) questions"
        case .finished: "Claude is done"
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if !card.project.isEmpty { parts.append(card.project) }
        if waiting > 0 { parts.append("\(waiting) more waiting") }
        return parts.isEmpty ? "Claude Code" : parts.joined(separator: " · ")
    }

    // MARK: Permission

    private func permission(_ request: ClaudeRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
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
                CardButton(title: "Deny") { bridge.answer(card, .deny) }
                CardButton(title: "Always allow") { bridge.answer(card, .always) }
                CardButton(title: "Allow", isPrimary: true) { bridge.answer(card, .allow) }
            }
            .disabled(!armed)
            .opacity(armed ? 1 : 0.45)
        }
    }

    // MARK: Questions

    private func questionsView(_ questions: [ClaudeQuestion]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(questions) { question in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(question.text)
                                .font(.system(size: 12, weight: .medium))
                                .fixedSize(horizontal: false, vertical: true)
                            FlowOptions(question: question, picked: picks[question.text] ?? []) { label in
                                toggle(label, in: question)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 150)
            HStack(spacing: 8) {
                CardButton(title: "Answer in Claude") { bridge.dismiss(card) }
                CardButton(title: "Send", isPrimary: true) {
                    bridge.answer(card, answers: answers(for: questions))
                }
                .disabled(!questions.allSatisfy { !(picks[$0.text] ?? []).isEmpty })
            }
            .disabled(!armed)
            .opacity(armed ? 1 : 0.45)
        }
    }

    private func toggle(_ label: String, in question: ClaudeQuestion) {
        guard armed else { return }
        var set = picks[question.text] ?? []
        if question.allowsMany {
            if set.contains(label) { set.remove(label) } else { set.insert(label) }
        } else {
            set = [label]
        }
        picks[question.text] = set
    }

    /// Question text → chosen labels, in the options' order, joined with ", ".
    private func answers(for questions: [ClaudeQuestion]) -> [String: String] {
        var result: [String: String] = [:]
        for question in questions {
            let chosen = picks[question.text] ?? []
            result[question.text] = question.options.map(\.label).filter(chosen.contains).joined(separator: ", ")
        }
        return result
    }

    // MARK: Finished

    private func finished(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !message.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.8))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 64)
            }
            HStack(spacing: 8) {
                TextField("Reply to Claude…", text: $replyText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($replyFocused)
                    .onSubmit(send)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Capsule().fill(Color.white.opacity(0.1)))
                    .simultaneousGesture(TapGesture().onEnded {
                        onNeedsKeyboard()
                        replyFocused = true
                    })
                CardButton(title: "Done", width: 64) { bridge.dismiss(card) }
                    .disabled(!armed)
                CardButton(title: "Send", isPrimary: true, width: 64, action: send)
                    .disabled(!armed || replyText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func send() {
        guard armed else { return }
        bridge.reply(card, text: replyText)
    }
}

/// The options of one question as tappable chips.
private struct FlowOptions: View {
    let question: ClaudeQuestion
    let picked: Set<String>
    let onTap: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(question.options) { option in
                Button { onTap(option.label) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: icon(for: option))
                            .font(.system(size: 12))
                            .foregroundStyle(picked.contains(option.label) ? Color.orange : Color.white.opacity(0.5))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(option.label)
                                .font(.system(size: 12, weight: .semibold))
                            if !option.detail.isEmpty {
                                Text(option.detail)
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color.white.opacity(0.5))
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(picked.contains(option.label) ? 0.16 : 0.07))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func icon(for option: ClaudeQuestion.Option) -> String {
        let on = picked.contains(option.label)
        if question.allowsMany { return on ? "checkmark.square.fill" : "square" }
        return on ? "largecircle.fill.circle" : "circle"
    }
}

/// What each running Claude session is doing.
private struct ClaudeWorkingList: View {
    let working: [String: ClaudeWork]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 8) {
                ForEach(working.values.sorted { $0.since < $1.since }, id: \.since) { work in
                    HStack(spacing: 9) {
                        ClaudeMark(size: 20, isActive: true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(work.project.isEmpty ? "Claude" : work.project)
                                .font(.system(size: 12, weight: .semibold))
                            Text(work.action.isEmpty ? "Working…" : work.action)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.white.opacity(0.6))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text(Duration.seconds(context.date.timeIntervalSince(work.since).rounded())
                            .formatted(.time(pattern: .minuteSecond)))
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
        }
    }
}

/// Claude's mark: its app icon, gently pulsing while it works. The pulse is a
/// Core Animation loop, so it costs almost nothing (a SwiftUI repeating
/// animation redraws the view every frame).
struct ClaudeMark: View {
    let size: CGFloat
    let isActive: Bool

    var body: some View {
        PulsingImage(
            image: ClaudeBridge.claudeIcon ?? NSImage(systemSymbolName: "sparkle", accessibilityDescription: "Claude") ?? NSImage(),
            pulses: isActive
        )
        .frame(width: size, height: size)
    }
}

private struct PulsingImage: NSViewRepresentable {
    let image: NSImage
    let pulses: Bool

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.wantsLayer = true
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        view.image = image
        let key = "canopy.pulse"
        if pulses, view.layer?.animation(forKey: key) == nil {
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1
            pulse.toValue = 0.5
            pulse.duration = 0.9
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            view.layer?.add(pulse, forKey: key)
        } else if !pulses {
            view.layer?.removeAnimation(forKey: key)
        }
    }
}

/// AppKit's small spinner: animated by the system, cheap to keep running.
struct SmallSpinner: NSViewRepresentable {
    func makeNSView(context: Context) -> NSProgressIndicator {
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.startAnimation(nil)
        return spinner
    }

    func updateNSView(_ spinner: NSProgressIndicator, context: Context) {}
}

private struct CardButton: View {
    let title: String
    var isPrimary = false
    var width: CGFloat?
    let action: () -> Void
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: width == nil ? .infinity : nil)
                .frame(width: width, height: 28)
                .background(Capsule().fill(fill.opacity(isHovering && isEnabled ? 1 : 0.85)))
                .opacity(isEnabled ? 1 : 0.5)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }

    private var fill: Color {
        isPrimary ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color.white.opacity(0.1)
    }
}
