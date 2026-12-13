import Combine
import SwiftUI

enum NotchTab: Hashable {
    case nowPlaying
    case lyrics
    case shelf
    case weather
    case claude
}

struct HUDState: Equatable {
    enum Kind: Equatable {
        case volume
        case brightness
    }

    var kind: Kind
    /// 0…1
    var level: Float
    var isMuted = false

    var displayLevel: Float { isMuted ? 0 : level }

    var symbol: String {
        switch kind {
        case .brightness:
            return level < 0.4 ? "sun.min.fill" : "sun.max.fill"
        case .volume:
            if isMuted || level <= 0 { return "speaker.slash.fill" }
            if level < 0.34 { return "speaker.wave.1.fill" }
            if level < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }
    }
}

struct Banner: Identifiable, Equatable {
    enum Kind: Equatable {
        /// "Now playing" when the song changes.
        case track
        /// A mirrored notification from another app.
        case notification(bundleIdentifier: String)
        /// Headphones connected (AirPods, Beats, …).
        case device
        /// Something landed on the Shelf (e.g. by AirDrop).
        case shelf
    }

    let id = UUID()
    var kind: Kind
    var icon: NSImage?
    /// SF Symbol shown instead of `icon` (e.g. AirPods).
    var symbol: String?
    var title: String
    var subtitle: String

    static func == (lhs: Banner, rhs: Banner) -> Bool { lhs.id == rhs.id }
}

/// Short status beside the camera: charging, unplugged, low battery, Low Power Mode.
struct StatusPill: Equatable {
    var symbol: String
    var tint: Color
    var label: String
    var value: String
    /// Battery fill (0…1) for the animated battery glyph; nil hides the glyph.
    var batteryLevel: Double?
    var isCharging = false
}

/// What the closed notch shows, most important first.
enum ClosedPresentation: Equatable {
    case idle
    case activity(withLyrics: Bool)
    case hud(HUDState)
    case status(StatusPill)
    case banner(Banner)
    /// Claude is working and nothing else is showing.
    case claudeWorking
}

/// State the notch views render. The controller owns it and drives it.
@MainActor
final class NotchModel: ObservableObject {
    @Published var geometry: NotchGeometry?
    @Published var isOpen = false
    @Published var tab: NotchTab = .nowPlaying
    @Published var isDropTargeted = false
    @Published var hud: HUDState?
    @Published var status: StatusPill?
    @Published var banner: Banner?
    /// Music playing: artwork + bars beside the camera.
    @Published private(set) var showsActivity = false
    /// Synced lyrics line under the closed notch.
    @Published private(set) var showsClosedLyrics = false

    let nowPlaying: NowPlayingService
    let lyrics: LyricsService
    let shelf: ShelfStore
    let weather: WeatherService
    let claude: ClaudeBridge

    var onBannerTap: ((Banner) -> Void)?
    /// A card needs typing: make the notch take the keyboard.
    var onNeedsKeyboard: (() -> Void)?
    /// A Claude session is working and the "Claude is working" mark is turned on.
    @Published private(set) var claudeWorking = false
    /// The pointer is in the menu bar: keep the closed notch to the camera's size so
    /// the app menus and menu bar icons beside it stay visible and clickable.
    @Published var yieldsToMenuBar = false
    private var anyClaudeWork = false

    private var isPlaying = false
    private var hasSyncedLyrics = false
    private var cancellables: Set<AnyCancellable> = []

    init(nowPlaying: NowPlayingService, lyrics: LyricsService, shelf: ShelfStore, weather: WeatherService, claude: ClaudeBridge) {
        self.nowPlaying = nowPlaying
        self.lyrics = lyrics
        self.shelf = shelf
        self.weather = weather
        self.claude = claude
        claude.$working
            .map { !$0.isEmpty }
            .removeDuplicates()
            .sink { [weak self] working in
                MainActor.assumeIsolated {
                    self?.anyClaudeWork = working
                    self?.updateClaudeWorking()
                }
            }
            .store(in: &cancellables)
        // The Claude page's size follows its cards.
        claude.$cards
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        nowPlaying.$track
            .map { $0?.isPlaying ?? false }
            .removeDuplicates()
            .sink { [weak self] playing in
                MainActor.assumeIsolated {
                    self?.isPlaying = playing
                    self?.updateActivity()
                }
            }
            .store(in: &cancellables)

        lyrics.$status
            .map { $0 == .synced }
            .removeDuplicates()
            .sink { [weak self] synced in
                MainActor.assumeIsolated {
                    self?.hasSyncedLyrics = synced
                    self?.updateActivity()
                }
            }
            .store(in: &cancellables)
    }

    func updateActivity() {
        let activity = isPlaying && Prefs.isMusicActivityEnabled
        let lyricsLine = activity && hasSyncedLyrics && Prefs.bool(Prefs.closedLyrics)
        guard activity != showsActivity || lyricsLine != showsClosedLyrics else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            showsActivity = activity
            showsClosedLyrics = lyricsLine
        }
    }

    func updateClaudeWorking() {
        let shown = anyClaudeWork && Prefs.bool(Prefs.claudeWorkingMark)
        guard shown != claudeWorking else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { claudeWorking = shown }
    }

    var closedPresentation: ClosedPresentation {
        if let hud { return .hud(hud) }
        if let status, !yieldsToMenuBar { return .status(status) }
        if let banner { return .banner(banner) }
        // Music and Claude wait while you use the menu bar.
        if yieldsToMenuBar { return .idle }
        if showsActivity { return .activity(withLyrics: showsClosedLyrics) }
        if claudeWorking { return .claudeWorking }
        return .idle
    }

    /// Size of the open notch: compact for the player, taller for lyrics.
    var openSize: CGSize {
        let notchHeight = geometry?.notchSize.height ?? 32
        switch tab {
        case .nowPlaying: return CGSize(width: 340, height: notchHeight + 126)
        case .lyrics: return CGSize(width: 380, height: notchHeight + 196)
        case .shelf: return CGSize(width: 380, height: notchHeight + 132)
        case .weather: return CGSize(width: 380, height: notchHeight + 166)
        case .claude:
            switch claude.cards.first?.kind {
            case .permission: return CGSize(width: 400, height: notchHeight + 150)
            case .questions: return CGSize(width: 400, height: notchHeight + 262)
            case .finished(let message): return CGSize(width: 420, height: notchHeight + (message.isEmpty ? 100 : 170))
            case nil: return CGSize(width: 380, height: notchHeight + max(110, 30 + CGFloat(claude.working.count) * 40))
            }
        }
    }

    /// Size of the black shape while closed, including its curved "ears".
    var closedSize: CGSize {
        guard let geometry else { return .zero }
        let base = geometry.notchSize.width + NotchMetrics.closedTopRadius * 2
        let height = geometry.notchSize.height
        switch closedPresentation {
        case .idle:
            return CGSize(width: base, height: height)
        case .activity(let withLyrics):
            let width = base + (height * 1.15) * 2
            return withLyrics
                ? CGSize(width: max(width, 420), height: height + 26)
                : CGSize(width: width, height: height)
        case .hud:
            return CGSize(width: base + 112, height: height + 16)
        case .status:
            return CGSize(width: base + 260, height: height)
        case .banner:
            return CGSize(width: max(base + 160, 420), height: height + 66)
        case .claudeWorking:
            return CGSize(width: base + (height * 1.15) * 2, height: height)
        }
    }
}
