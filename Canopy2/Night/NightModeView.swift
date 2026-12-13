import SwiftUI

struct NightModeView: View {
    @ObservedObject var player: NowPlayingService
    @ObservedObject var lyrics: LyricsService
    /// Not observed here: only the views that draw levels redraw with them.
    let levels: AudioLevels
    /// Height of the menu bar / notch area at the top of the screen.
    let topInset: CGFloat
    let onClose: () -> Void
    /// Set to false just before the window goes away, so every view's onDisappear
    /// runs (releasing the audio tap, cancelling timers).
    var isShowing = true

    @AppStorage(Prefs.nightLyricsStyle) private var style = LyricsStyle.words.rawValue
    @AppStorage(Prefs.nightEdgeLight) private var edgeLight = EdgeLightMode.white.rawValue
    @AppStorage(Prefs.nightLook) private var lookValue = NightLook.light.rawValue
    @State private var showsControls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?

    private var lyricsStyle: LyricsStyle { LyricsStyle(rawValue: style) ?? .words }
    private var edgeLightMode: EdgeLightMode { EdgeLightMode(rawValue: edgeLight) ?? .white }
    private var look: NightLook { NightLook(rawValue: lookValue) ?? .light }
    private var hasSyncedLyrics: Bool { lyrics.status == .synced && player.track != nil }

    var body: some View {
        if isShowing {
            content
        } else {
            Color.black.ignoresSafeArea()
        }
    }

    private var content: some View {
        GeometryReader { proxy in
            ZStack {
                if look == .light {
                    LightBackdrop(player: player)
                } else {
                    DesktopBackground(player: player)
                    Color.black.opacity(0.32)
                }

                if let color = edgeLightMode.color(palette: player.palette) {
                    EdgeLight(levels: levels, color: color, strength: look == .light ? 0.75 : 1)
                }

                VStack(spacing: 0) {
                    NightClock(size: min(116, proxy.size.height * 0.115), silver: look == .light)
                        .padding(.top, max(topInset, 30) + 8)
                    lyricsContent(in: proxy.size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 70)
                        .padding(.bottom, 80)
                        // White words stay readable where they cross the light backdrop.
                        .shadow(color: .black.opacity(look == .light ? 0.45 : 0), radius: 7, y: 2)
                }

                controls
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(28)

                if let toast {
                    Text(toast)
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(Color.black.opacity(0.45)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 34)
                        .transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .onContinuousHover { _ in poke() }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .onAppear { poke() }
        .onDisappear {
            hideTask?.cancel()
            toastTask?.cancel()
        }
    }

    @ViewBuilder
    private func lyricsContent(in size: CGSize) -> some View {
        switch lyricsStyle {
        case .words where hasSyncedLyrics:
            WordByWordLyrics(player: player, lyrics: lyrics, size: min(124, size.height * 0.13))
                .transition(.opacity)
        case .constellation where hasSyncedLyrics:
            ConstellationLyrics(player: player, lyrics: lyrics)
                .transition(.opacity)
        case .wave:
            VisualizerLyrics(player: player, lyrics: lyrics, levels: levels)
                .transition(.opacity)
        default:
            NightArtwork(player: player, lyrics: lyrics, side: min(300, size.height * 0.34))
                .transition(.opacity)
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            ListeningBadge(levels: levels)
            NightButton(symbol: "textformat", help: "Lyrics style: \(lyricsStyle.title)") {
                let all = LyricsStyle.allCases
                let next = all[((all.firstIndex(of: lyricsStyle) ?? 0) + 1) % all.count]
                withAnimation(.easeInOut(duration: 0.4)) { style = next.rawValue }
                show(toast: next.title)
            }
            NightButton(symbol: edgeLightMode.symbol, help: "Edge light: \(edgeLightMode.title)") {
                let all = EdgeLightMode.allCases
                let next = all[((all.firstIndex(of: edgeLightMode) ?? 0) + 1) % all.count]
                withAnimation(.easeInOut(duration: 0.4)) { edgeLight = next.rawValue }
                show(toast: "Edge light: \(next.title)")
            }
            NightButton(symbol: "xmark", help: "Leave Night Mode (Esc)", action: onClose)
        }
        .opacity(showsControls ? 1 : 0)
        .animation(.easeInOut(duration: 0.3), value: showsControls)
    }

    /// The mouse moved: show the buttons, then hide them and the pointer after a while.
    private func poke() {
        if !showsControls { showsControls = true }
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            showsControls = false
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    private func show(toast text: String) {
        withAnimation { toast = text }
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            withAnimation { toast = nil }
        }
    }
}

/// Date and time in a serif face.
struct NightClock: View {
    var size: CGFloat
    /// Brushed-silver figures, for the light backdrop.
    var silver = false

    private var fill: LinearGradient {
        silver
            ? LinearGradient(colors: [Color(white: 0.98), Color(white: 0.78), Color(white: 0.6)], startPoint: .top, endPoint: .bottom)
            : LinearGradient(colors: [Color.white.opacity(0.92)], startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 0) {
                // On the light backdrop the date is dark grey, like print; on the dark one, white.
                Text(context.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(.system(size: max(13, size * 0.17), weight: .semibold, design: .serif))
                    .foregroundStyle(silver ? Color(white: 0.32) : Color.white.opacity(0.75))
                    .shadow(color: silver ? .white.opacity(0.7) : .black.opacity(0.3), radius: silver ? 1 : 18, y: silver ? 0.5 : 6)
                Text(DesktopClock.timeFormatter.string(from: context.date))
                    .font(.system(size: size, weight: .regular, design: .serif))
                    .monospacedDigit()
                    .foregroundStyle(fill)
                    .shadow(color: .black.opacity(silver ? 0.55 : 0.3), radius: silver ? 3 : 18, y: silver ? 1.5 : 6)
                    .shadow(color: .black.opacity(silver ? 0.25 : 0), radius: 14, y: 4)
            }
        }
    }
}

/// The light look: a soft, bright screen (it lights the room) with the artwork as
/// a column down the middle, fading out at its sides.
private struct LightBackdrop: View {
    @ObservedObject var player: NowPlayingService

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(
                    colors: [Color(white: 0.84), Color(white: 0.74), Color(white: 0.8)],
                    startPoint: .top, endPoint: .bottom
                )
                if let artwork = player.artwork {
                    Image(nsImage: artwork)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.height * 0.75, height: proxy.size.height)
                        .clipped()
                        .blur(radius: 10)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: .black, location: 0.28),
                                    .init(color: .black, location: 0.72),
                                    .init(color: .clear, location: 1),
                                ],
                                startPoint: .leading, endPoint: .trailing
                            )
                        )
                        .transition(.opacity)
                        .id(ObjectIdentifier(artwork))
                } else {
                    Color.black.opacity(0.55)
                        .frame(width: proxy.size.height * 0.75)
                        .blur(radius: 60)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .animation(.easeInOut(duration: 1.2), value: player.artwork.map(ObjectIdentifier.init))
        }
    }
}

/// Artwork with the small player (and the current lyric line) under it.
private struct NightArtwork: View {
    @ObservedObject var player: NowPlayingService
    @ObservedObject var lyrics: LyricsService
    let side: CGFloat

    var body: some View {
        VStack(spacing: 18) {
            // The artwork in a white mat, like a framed print.
            ArtworkView(image: player.artwork, size: side * 0.8, cornerRadius: 2)
                .padding(side * 0.1)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(white: 0.95)))
                .shadow(color: .black.opacity(0.45), radius: 26, y: 12)
            LockScreenControls(player: player, lyrics: lyrics)
                .frame(width: 290)
                .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
        }
    }
}

/// A bright line along the screen edges with a wide glow behind it, both pulsing
/// with the music.
struct EdgeLight: View {
    @ObservedObject var levels: AudioLevels
    let color: Color
    /// Scales the glow's reach (the light look needs less, or it whites out the screen).
    var strength: CGFloat = 1

    var body: some View {
        let pulse = Double(levels.level)
        ZStack {
            // Wide glow spilling into the screen.
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(color, lineWidth: 150 * strength)
                .blur(radius: 80 * strength)
                .opacity((0.55 + 0.45 * pulse) * Double(strength))
            // Tighter, brighter band.
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(color, lineWidth: 34 * strength)
                .blur(radius: 14 * strength)
                .opacity(0.8 + 0.2 * pulse)
            // The lit rim itself.
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white, lineWidth: 8)
                .blur(radius: 2)
        }
        .blendMode(.plusLighter)
        .allowsHitTesting(false)
        .onAppear { levels.retain() }
        .onDisappear { levels.release() }
    }
}

/// Whether the visuals follow the real music: shown with the buttons.
private struct ListeningBadge: View {
    @ObservedObject var levels: AudioLevels
    @AppStorage(Prefs.reactToMusic) private var reactToMusic = true

    var body: some View {
        if reactToMusic, levels.listening != .idle {
            Label(levels.listening == .hearing ? "Following the music" : levels.listening.title,
                  systemImage: levels.listening.symbol)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Capsule().fill(Color.black.opacity(0.35)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                .help(levels.listening == .silent ? "Settings → Night shows how to allow it" : "")
        }
    }
}

private struct NightButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.black.opacity(isHovering ? 0.55 : 0.35)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { isHovering = $0 }
    }
}
