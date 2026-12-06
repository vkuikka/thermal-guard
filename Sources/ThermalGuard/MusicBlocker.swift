import AppKit

/// Closes Apple Music as soon as it opens, and can play Spotify in its place.
/// macOS opens Apple Music when the play key on the keyboard or on headphones is pressed and no other app plays sound.
@MainActor
enum MusicBlocker {
    private static let spotify = "com.spotify.client"
    private static var observer: NSObjectProtocol?
    private static var playSpotify = false
    private static var playTimer: Timer?

    static func set(on: Bool, playSpotify: Bool) {
        self.playSpotify = playSpotify
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        guard on, !Demo.isOn else { return }
        // The notification comes before Apple Music shows a window, so nothing is seen on screen.
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willLaunchApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == "com.apple.Music" else { return }
            app?.forceTerminate()
            MainActor.assumeIsolated { if self.playSpotify { startSpotify() } }
        }
    }

    /// Opens Spotify without bringing it to the front and tells it to play.
    private static func startSpotify() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: spotify) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { play(triesLeft: 10) } }
        }
    }

    /// Spotify needs a few seconds after it opens before it can play. So this tries every 1.5 s until it plays.
    private static func play(triesLeft: Int) {
        playTimer?.invalidate()
        let script = NSAppleScript(source: """
            tell application id "\(spotify)"
                if player state is not playing then play
                return player state is playing
            end tell
            """)
        var error: NSDictionary?
        let playing = script?.executeAndReturnError(&error).booleanValue ?? false
        // -1743 means that the user did not allow Thermal Guard to control Spotify.
        let notAllowed = (error?[NSAppleScript.errorNumber] as? Int) == -1743
        guard !playing, !notAllowed, triesLeft > 1 else { return }
        playTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { _ in
            MainActor.assumeIsolated { play(triesLeft: triesLeft - 1) }
        }
    }
}
