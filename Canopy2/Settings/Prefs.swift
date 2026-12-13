import Foundation
import SwiftUI

/// UserDefaults keys shared by the settings screen (@AppStorage) and the controllers.
enum Prefs {
    // General
    static let showOnNotchless = "showOnNotchless"

    // Media
    static let mediaSource = "mediaSource"            // MediaSourcePreference raw value
    static let showMusicActivity = "showMusicActivity"
    static let trackBanner = "trackBanner"
    static let lyricsEnabled = "lyricsEnabled"
    static let closedLyrics = "closedLyrics"

    // Notifications
    static let notificationMirroring = "notificationMirroring"

    // HUD
    static let volumeHUD = "volumeHUD"
    static let replaceSystemHUD = "replaceSystemHUD"

    // Widget
    static let widgetEnabled = "widgetEnabled"
    static let widgetPreset = "widgetPreset"          // WidgetPreset raw value
    static let lockScreenWidget = "lockScreenWidget"
    static let lockScreenPosition = "lockScreenPosition" // LockScreenPosition raw value
    static let lockScreenBackground = "lockScreenBackground"
    static let lockScreenInfoRow = "lockScreenInfoRow"

    // Status
    static let batteryAlerts = "batteryAlerts"
    static let headphoneBanner = "headphoneBanner"
    static let weatherEnabled = "weatherEnabled"
    static let weatherUnit = "weatherUnit"               // TemperatureUnit raw value
    static let weatherCity = "weatherCity"               // empty = use Location Services

    // Lyrics styles
    static let lockScreenLyricsStyle = "lockScreenLyricsStyle"   // LyricsStyle raw value
    static let desktopLyricsStyle = "desktopLyricsStyle"         // LyricsStyle raw value

    // Claude
    static let claudeRequests = "claudeRequests"
    static let claudeFinished = "claudeFinished"
    /// Claude's mark and spinner beside the camera while a session works.
    static let claudeWorkingMark = "claudeWorkingMark"

    // Night Mode
    static let nightLyricsStyle = "nightLyricsStyle"     // LyricsStyle raw value
    static let nightEdgeLight = "nightEdgeLight"         // EdgeLightMode raw value
    static let nightLook = "nightLook"                   // NightLook raw value
    static let reactToMusic = "reactToMusic"

    // Desktop skin
    static let desktopSkin = "desktopSkin"
    static let musicTarget = "musicTarget"               // MusicTarget raw value

    // Shelf
    static let shelfPaths = "shelfPaths"
    static let airDropShelf = "airDropShelf"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            showOnNotchless: true,
            mediaSource: MediaSourcePreference.automatic.rawValue,
            showMusicActivity: true,
            trackBanner: true,
            lyricsEnabled: true,
            closedLyrics: false,
            notificationMirroring: false,
            volumeHUD: true,
            replaceSystemHUD: false,
            widgetEnabled: false,
            widgetPreset: WidgetPreset.lockScreen.rawValue,
            lockScreenWidget: false,
            lockScreenPosition: LockScreenPosition.center.rawValue,
            lockScreenBackground: false,
            lockScreenInfoRow: true,
            batteryAlerts: true,
            headphoneBanner: true,
            weatherEnabled: true,
            weatherUnit: TemperatureUnit.localDefault.rawValue,
            weatherCity: "",
            desktopSkin: false,
            lockScreenLyricsStyle: LyricsStyle.lines.rawValue,
            desktopLyricsStyle: LyricsStyle.constellation.rawValue,
            nightLyricsStyle: LyricsStyle.words.rawValue,
            nightEdgeLight: EdgeLightMode.white.rawValue,
            nightLook: NightLook.light.rawValue,
            reactToMusic: true,
            claudeRequests: true,
            claudeFinished: false,
            claudeWorkingMark: false,
            airDropShelf: true,
            musicTarget: MusicTarget.automatic.rawValue,
        ])
    }

    static func bool(_ key: String) -> Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    static func string(_ key: String) -> String {
        UserDefaults.standard.string(forKey: key) ?? ""
    }

    static var isNotchlessEnabled: Bool { bool(showOnNotchless) }
    static var isMusicActivityEnabled: Bool { bool(showMusicActivity) }

    /// Snapshot of every setting, so observers can tell which ones changed.
    static func snapshot() -> [String: String] {
        let keys = [
            showOnNotchless, mediaSource, showMusicActivity, trackBanner, lyricsEnabled, closedLyrics,
            notificationMirroring, volumeHUD, replaceSystemHUD, widgetEnabled, widgetPreset, lockScreenWidget,
            batteryAlerts, headphoneBanner, weatherEnabled, weatherUnit, weatherCity, desktopSkin, airDropShelf,
            claudeRequests, claudeFinished, claudeWorkingMark,
        ]
        var result: [String: String] = [:]
        for key in keys {
            result[key] = UserDefaults.standard.object(forKey: key).map { "\($0)" } ?? ""
        }
        return result
    }
}

enum MediaSourcePreference: String, CaseIterable, Identifiable {
    /// Every app (browsers, Podcasts, VLC…) through MediaRemote, falling back to AppleScript.
    case automatic
    /// Only Music and Spotify, through AppleScript.
    case appleScript

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "All apps (recommended)"
        case .appleScript: "Music and Spotify only"
        }
    }
}

enum WidgetPreset: String, CaseIterable, Identifiable {
    case lockScreen
    case nowPlaying
    case lyrics
    case clock

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lockScreen: "Clock + Now Playing"
        case .nowPlaying: "Now Playing"
        case .lyrics: "Lyrics"
        case .clock: "Minimal Clock"
        }
    }
}

/// Where the lock-screen player goes. "Under the clock" shows big artwork with the
/// controls below it, sized to stay between the clock and the user picture.
/// The corners show just the controls.
enum LockScreenPosition: String, CaseIterable, Identifiable {
    case center
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .center: "Under the clock (artwork + controls)"
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        }
    }

    /// Window frame for a card of `size` on `screen` (screen coordinates).
    func frame(for size: CGSize, on screen: NSRect) -> NSRect {
        let margin: CGFloat = 48
        let x: CGFloat
        let y: CGFloat
        switch self {
        case .center:
            x = screen.midX - size.width / 2
            y = screen.midY - size.height / 2
        case .topLeft:
            x = screen.minX + margin
            y = screen.maxY - size.height - margin * 1.5
        case .topRight:
            x = screen.maxX - size.width - margin
            y = screen.maxY - size.height - margin * 1.5
        case .bottomLeft:
            x = screen.minX + margin
            y = screen.minY + margin
        case .bottomRight:
            x = screen.maxX - size.width - margin
            y = screen.minY + margin
        }
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}

/// How synced lyrics are drawn on the lock screen, the desktop skin and in Night Mode.
enum LyricsStyle: String, CaseIterable, Identifiable {
    /// Artwork with the current line (desktop, Night Mode) or scrolling lines (lock screen).
    case lines
    /// The word being sung, huge, between the one before and the one after.
    case words
    /// Words appear one by one as a star chart.
    case constellation
    /// An arc of spikes moving with the music, next to the scrolling lyrics.
    case wave

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lines: "Lines"
        case .words: "Word by word"
        case .constellation: "Constellation"
        case .wave: "Visualizer"
        }
    }

    /// The styles that fit the lock screen's space.
    static let lockScreenCases: [LyricsStyle] = [.lines, .words, .constellation]
}

/// The light around the screen edges in Night Mode.
enum EdgeLightMode: String, CaseIterable, Identifiable {
    case artwork
    case white
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .artwork: "Artwork color"
        case .white: "White"
        case .off: "Off"
        }
    }

    var symbol: String {
        switch self {
        case .artwork: "lightbulb.led.fill"
        case .white: "lightbulb.fill"
        case .off: "lightbulb.slash"
        }
    }

    func color(palette: ArtworkPalette) -> Color? {
        switch self {
        // Lightened so it reads as light, not as more of the background.
        case .artwork: Color(nsColor: palette.primary.blended(withFraction: 0.4, of: .white) ?? palette.primary)
        case .white: Color.white
        case .off: nil
        }
    }
}

/// Night Mode's backdrop.
enum NightLook: String, CaseIterable, Identifiable {
    /// A bright, glowing screen with the artwork as a soft column down the middle.
    case light
    /// The artwork, blurred and dimmed, filling the screen.
    case dark

    var id: String { rawValue }
    var title: String { self == .light ? "Light" : "Dark" }
}
