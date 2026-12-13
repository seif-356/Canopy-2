import Combine
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var nowPlaying: NowPlayingService
    @ObservedObject var notifications: NotificationMirror
    @ObservedObject var weather: WeatherService
    @ObservedObject var headphones: AirPodsMonitor
    let levels: AudioLevels

    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            MediaSettings(nowPlaying: nowPlaying)
                .tabItem { Label("Media", systemImage: "music.note") }
            NotificationSettings(notifications: notifications)
                .tabItem { Label("Notifications", systemImage: "bell.badge") }
            HUDSettings()
                .tabItem { Label("Volume & Brightness", systemImage: "speaker.wave.2") }
            StatusSettings(weather: weather, headphones: headphones)
                .tabItem { Label("Status", systemImage: "battery.75percent") }
            WidgetSettings()
                .tabItem { Label("Widget", systemImage: "rectangle.on.rectangle") }
            NightSettings(levels: levels)
                .tabItem { Label("Night", systemImage: "moon.stars") }
            AboutSettings()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 700, height: 500)
        .onAppear { NSApp.activate() }
    }
}

private struct GeneralSettings: View {
    @AppStorage(Prefs.showOnNotchless) private var showOnNotchless = true
    @AppStorage(Prefs.airDropShelf) private var airDropShelf = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) }))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                Toggle("Show a notch on displays without one", isOn: $showOnNotchless)
                Toggle("Animate AirDrops and put them on the Shelf", isOn: $airDropShelf)
            } footer: {
                Text("Hover over the notch to open it. Drag files onto it to put them on the shelf. AirDrop arrivals are found in your Downloads folder, so macOS asks once to allow access to it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct MediaSettings: View {
    @ObservedObject var nowPlaying: NowPlayingService
    @AppStorage(Prefs.mediaSource) private var mediaSource = MediaSourcePreference.automatic.rawValue
    @AppStorage(Prefs.showMusicActivity) private var showMusicActivity = true
    @AppStorage(Prefs.trackBanner) private var trackBanner = true
    @AppStorage(Prefs.lyricsEnabled) private var lyricsEnabled = true
    @AppStorage(Prefs.closedLyrics) private var closedLyrics = false

    var body: some View {
        Form {
            Section {
                Picker("Show media from", selection: $mediaSource) {
                    ForEach(MediaSourcePreference.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
                LabeledContent("In use", value: nowPlaying.sourceDescription)
            } footer: {
                Text("\"All apps\" covers browsers, Podcasts, VLC and anything else that shows up in Control Center.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Show artwork and bars beside the camera while playing", isOn: $showMusicActivity)
                Toggle("Show a banner when the song changes", isOn: $trackBanner)
            }
            Section {
                Toggle("Synced lyrics", isOn: $lyricsEnabled)
                Toggle("Show the current line under the closed notch", isOn: $closedLyrics)
                    .disabled(!lyricsEnabled || !showMusicActivity)
            } footer: {
                Text("Lyrics come from LRCLIB (lrclib.net), a free, open lyrics database.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct NotificationSettings: View {
    @ObservedObject var notifications: NotificationMirror
    @AppStorage(Prefs.notificationMirroring) private var mirroring = false
    @AppStorage(Prefs.claudeRequests) private var claudeRequests = true
    @AppStorage(Prefs.claudeFinished) private var claudeFinished = false
    @AppStorage(Prefs.claudeWorkingMark) private var claudeWorkingMark = false

    var body: some View {
        Form {
            Section {
                Toggle("Show Claude's permission requests in the notch", isOn: $claudeRequests)
                Toggle("When Claude finishes, let me reply from the notch", isOn: $claudeFinished)
                    .disabled(!claudeRequests)
                Toggle("Show a spinner beside the camera while Claude works", isOn: $claudeWorkingMark)
                    .disabled(!claudeRequests)
            } header: {
                Text("Claude")
            } footer: {
                Text("""
                    Permission requests open the notch with Allow, Always allow and Deny, and \
                    Claude's questions with their answers to pick. Nothing is allowed or sent \
                    without a click; if you don't answer, Claude asks in its own window as usual. \
                    The spinner is off by default: with several sessions open it rarely stops. \
                    These use the Claude Code hook \
                    Coucou installed (if Coucou is running, it shows them instead).
                    Replying when Claude finishes adds Canopy 2's own hook to Claude Code's \
                    settings (~/.claude/settings.json, backed up first), for every Claude session \
                    on this Mac; new sessions pick it up. The reply box only shows when you're in \
                    another app, and holds that session for up to 80 seconds; Done lets it go.
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Show other apps' notifications in the notch", isOn: $mirroring)
                LabeledContent("Status", value: statusText)
                if notifications.status == .needsFullDiskAccess {
                    Button("Open Full Disk Access Settings") { SystemSettings.open(.fullDiskAccess) }
                }
            } footer: {
                Text("""
                    macOS has no public way to read other apps' notifications, so Canopy 2 reads the \
                    Notification Center database. That needs Full Disk Access: add Canopy2 in \
                    System Settings › Privacy & Security › Full Disk Access. Canopy 2 only reads new \
                    notifications and never sends them anywhere. To avoid seeing each one twice, set \
                    those apps' alert style to None in System Settings › Notifications.
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var statusText: String {
        switch notifications.status {
        case .off: "Off"
        case .running: "Working"
        case .needsFullDiskAccess: "Needs Full Disk Access"
        case .unavailable(let reason): reason
        }
    }
}

private struct HUDSettings: View {
    @AppStorage(Prefs.volumeHUD) private var volumeHUD = true
    @AppStorage(Prefs.replaceSystemHUD) private var replaceSystemHUD = false
    @State private var isTrusted = MediaKeyTap.isTrusted

    var body: some View {
        Form {
            Section {
                Toggle("Show volume changes in the notch", isOn: $volumeHUD)
            }
            Section {
                Toggle("Replace the macOS volume and brightness pop-ups", isOn: $replaceSystemHUD)
                LabeledContent("Accessibility", value: isTrusted ? "Allowed" : "Not allowed")
                if !isTrusted {
                    Button("Allow in Accessibility Settings…") {
                        MediaKeyTap.requestTrust()
                        SystemSettings.open(.accessibility)
                    }
                }
            } footer: {
                Text("""
                    To hide Apple's pop-up, Canopy 2 handles the volume, mute and brightness keys \
                    itself, which needs Accessibility permission. Each new build of the app has to be \
                    allowed again (remove the old Canopy2 entry first).
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            isTrusted = MediaKeyTap.isTrusted
        }
    }
}

private struct StatusSettings: View {
    @ObservedObject var weather: WeatherService
    @ObservedObject var headphones: AirPodsMonitor
    @AppStorage(Prefs.batteryAlerts) private var batteryAlerts = true
    @AppStorage(Prefs.headphoneBanner) private var headphoneBanner = true
    @AppStorage(Prefs.weatherEnabled) private var weatherEnabled = true
    @AppStorage(Prefs.weatherUnit) private var weatherUnit = TemperatureUnit.localDefault.rawValue
    @AppStorage(Prefs.weatherCity) private var weatherCity = ""

    var body: some View {
        Form {
            Section("Battery") {
                Toggle("Show charging, low battery and Low Power Mode in the notch", isOn: $batteryAlerts)
            }
            Section {
                Toggle("Show AirPods and headphones when they connect", isOn: $headphoneBanner)
                LabeledContent("Connected", value: headphones.connected.map { "\($0.name) — \($0.summary)" } ?? "None")
            } header: {
                Text("AirPods & headphones")
            } footer: {
                Text("Battery levels come from macOS's Bluetooth report; macOS may ask to allow Bluetooth access.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Show the weather", isOn: $weatherEnabled)
                Picker("Units", selection: $weatherUnit) {
                    ForEach(TemperatureUnit.allCases) { unit in
                        Text(unit.title).tag(unit.rawValue)
                    }
                }
                .disabled(!weatherEnabled)
                TextField("City", text: $weatherCity, prompt: Text("Leave empty to use your location"))
                    .disabled(!weatherEnabled)
                LabeledContent("Status", value: weather.status)
            } header: {
                Text("Weather")
            } footer: {
                Text("Weather from Open-Meteo (open-meteo.com), free and without an account. Only your approximate location or the city you type is sent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct WidgetSettings: View {
    @AppStorage(Prefs.widgetEnabled) private var widgetEnabled = false
    @AppStorage(Prefs.widgetPreset) private var widgetPreset = WidgetPreset.lockScreen.rawValue
    @AppStorage(Prefs.lockScreenWidget) private var lockScreenWidget = false
    @AppStorage(Prefs.lockScreenPosition) private var lockScreenPosition = LockScreenPosition.center.rawValue
    @AppStorage(Prefs.lockScreenBackground) private var lockScreenBackground = false
    @AppStorage(Prefs.lockScreenInfoRow) private var lockScreenInfoRow = true
    @AppStorage(Prefs.desktopSkin) private var desktopSkin = false
    @AppStorage(Prefs.musicTarget) private var musicTarget = MusicTarget.automatic.rawValue
    @AppStorage(Prefs.desktopLyricsStyle) private var desktopLyricsStyle = LyricsStyle.constellation.rawValue
    @AppStorage(Prefs.lockScreenLyricsStyle) private var lockScreenLyricsStyle = LyricsStyle.lines.rawValue

    var body: some View {
        Form {
            Section {
                Toggle("Show the widget on the desktop", isOn: $widgetEnabled)
                Picker("Layout", selection: $widgetPreset) {
                    ForEach(WidgetPreset.allCases) { preset in
                        Text(preset.title).tag(preset.rawValue)
                    }
                }
                .disabled(!widgetEnabled)
            } footer: {
                Text("Drag the bar at the top of the widget to move it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Desktop skin", isOn: $desktopSkin)
                Picker("Open search results in", selection: $musicTarget) {
                    ForEach(MusicTarget.allCases) { target in
                        Text(target.title).tag(target.rawValue)
                    }
                }
                .disabled(!desktopSkin)
                Picker("Lyrics", selection: $desktopLyricsStyle) {
                    ForEach(LyricsStyle.allCases) { style in
                        Text(style.title).tag(style.rawValue)
                    }
                }
                .disabled(!desktopSkin)
            } footer: {
                Text("""
                    Covers the desktop with the playing song's artwork, a big clock, recently played \
                    songs, a player bar and Apple Music search. App windows stay on top. Toggle it \
                    from the menu bar icon too.
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Show Now Playing on the lock screen (experimental)", isOn: $lockScreenWidget)
                Picker("Position", selection: $lockScreenPosition) {
                    ForEach(LockScreenPosition.allCases) { position in
                        Text(position.title).tag(position.rawValue)
                    }
                }
                .disabled(!lockScreenWidget)
                Toggle("Use the album art as the lock screen background (changes your wallpaper while locked)", isOn: $lockScreenBackground)
                    .disabled(!lockScreenWidget)
                Toggle("Show weather, battery and AirPods under the clock", isOn: $lockScreenInfoRow)
                    .disabled(!lockScreenWidget)
                Picker("Lyrics", selection: $lockScreenLyricsStyle) {
                    ForEach(LyricsStyle.lockScreenCases) { style in
                        Text(style.title).tag(style.rawValue)
                    }
                }
                .disabled(!lockScreenWidget)
            } footer: {
                Text("""
                    The background works by swapping your desktop picture (which macOS shows on \
                    the lock screen) for a blurred copy of the artwork while the Mac is locked, \
                    and putting yours back when you unlock. It's skipped if your desktop picture \
                    isn't a regular image file, so aerial and live wallpapers are never touched.
                    The lock screen player itself uses private macOS APIs that Apple can change \
                    in any update. If your Mac \
                    misbehaves at the lock screen, turn this off.
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct NightSettings: View {
    @ObservedObject var levels: AudioLevels
    @AppStorage(Prefs.nightLyricsStyle) private var style = LyricsStyle.words.rawValue
    @AppStorage(Prefs.nightEdgeLight) private var edgeLight = EdgeLightMode.white.rawValue
    @AppStorage(Prefs.nightLook) private var nightLook = NightLook.light.rawValue
    @AppStorage(Prefs.reactToMusic) private var reactToMusic = true

    var body: some View {
        Form {
            Section {
                Button("Start Night Mode") { NightModeController.shared.show() }
                Picker("Lyrics", selection: $style) {
                    ForEach(LyricsStyle.allCases) { style in
                        Text(style.title).tag(style.rawValue)
                    }
                }
                Picker("Look", selection: $nightLook) {
                    ForEach(NightLook.allCases) { look in
                        Text(look.title).tag(look.rawValue)
                    }
                }
                Picker("Edge light", selection: $edgeLight) {
                    ForEach(EdgeLightMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
            } footer: {
                Text("""
                    Fills the screen with a big clock, the lyrics and a light around the edges, \
                    and keeps the display awake. Esc leaves, Space plays or pauses, the arrow keys \
                    skip. Move the mouse for buttons to change the style and the light. Also in the \
                    menu bar icon (⌘N while its menu is open).
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Make the visualizer and edge light react to the music", isOn: $reactToMusic)
                LabeledContent("System Audio Recording") {
                    TimelineView(.periodic(from: .now, by: 2)) { _ in
                        Text(AudioCapturePermission.state.title)
                    }
                }
                LabeledContent("Listening") {
                    Label(levels.listening.title, systemImage: levels.listening.symbol)
                        .foregroundStyle(levels.listening == .hearing ? Color.green : Color.secondary)
                }
                HStack {
                    Button("Test for 6 seconds") { levels.test() }
                        .disabled(!reactToMusic)
                    Button("Open Privacy Settings") { AudioCapturePermission.openSettings() }
                }
            } footer: {
                Text("""
                    Listens to the sound your Mac plays and keeps only how loud it is; nothing is \
                    recorded or saved. Needs macOS 14.2 or later. macOS asks for System Audio \
                    Recording permission the first time (Test does that too) and shows its \
                    recording indicator while Night Mode or the visualizer is on screen. If it \
                    says no sound came through, turn Canopy 2 on in Privacy Settings under \
                    System Audio Recording, then quit and reopen Canopy 2. Off, or without \
                    permission, they move on their own instead.
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AboutSettings: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: version)
                Link("Source code on GitHub", destination: URL(string: "https://github.com/seif-356/Canopy-2")!)
            }
            Section("Credits") {
                Text("System-wide media uses mediaremote-adapter by Jonas van den Berg (BSD 3-Clause License).")
                Text("Lyrics from LRCLIB (lrclib.net).")
            }
            .font(.callout)
        }
        .formStyle(.grouped)
    }
}
