import AVFoundation
import MediaPlayer
import Observation

/// Plays one episode at a time, and keeps playing when the screen locks.
///
/// Background playback is the entire point — these are commute episodes, and a
/// player that stops when the phone goes in a pocket is no use. That needs
/// three things that are easy to half-do: the `audio` background mode in
/// Info.plist, an AVAudioSession in the `.playback` category, and the lock
/// screen wired to the same controls. All three are here; remove any one and
/// playback dies at the pocket.
///
/// Positions are written on every pause, every switch and every tick, because
/// an app suspended in the background is not told it is about to be killed. A
/// position saved only on pause is a position lost whenever the system reclaims
/// the app mid-episode, which on a commute is most of the time.
@Observable
final class AudioPlayer {

    private(set) var episode: AudioLibrary.Episode?
    private(set) var isPlaying = false
    private(set) var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 0

    /// Set when a file will not open. Surfaced in the UI rather than logged,
    /// because the likely cause — an episode evicted from under a tapped row —
    /// is something the listener can act on.
    private(set) var failure: String?

    /// 1.0, 1.25, 1.5. Faster than that and the hosts stop being intelligible,
    /// which defeats the purpose of listening to them.
    static let rates: [Float] = [1.0, 1.25, 1.5]

    var rate: Float = 1.0 {
        didSet {
            player?.rate = rate
            refreshNowPlaying()
        }
    }

    /// How far a skip moves. 15s is one lost sentence, roughly.
    static let skipInterval: TimeInterval = 15

    private var player: AVAudioPlayer?
    private var ticker: Timer?
    private let defaults: UserDefaults
    private var remoteCommandsWired = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Transport

    func play(_ episode: AudioLibrary.Episode) {
        if self.episode?.fileName == episode.fileName {
            resume()
            return
        }
        persist()

        guard episode.isDownloaded else {
            failure = "\(episode.title) is not downloaded yet."
            return
        }
        do {
            try activateSession()
            let player = try AVAudioPlayer(contentsOf: episode.url)
            player.enableRate = true
            player.rate = rate
            player.prepareToPlay()

            let saved = AudioLibrary.savedPosition(
                fileName: episode.fileName,
                defaults: defaults
            )
            player.currentTime = AudioLibrary.resumePoint(
                saved: saved,
                duration: player.duration
            )

            self.player = player
            self.episode = episode
            duration = player.duration
            position = player.currentTime
            failure = nil

            wireRemoteCommands()
            resume()
        } catch {
            failure = "Could not play \(episode.title): \(error.localizedDescription)"
            self.player = nil
            self.episode = nil
            isPlaying = false
        }
    }

    func resume() {
        guard let player else { return }
        try? activateSession()
        player.rate = rate
        player.play()
        isPlaying = true
        startTicking()
        refreshNowPlaying()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        stopTicking()
        persist()
        refreshNowPlaying()
    }

    func toggle() {
        isPlaying ? pause() : resume()
    }

    /// Put the episode down entirely, keeping its position.
    func stop() {
        persist()
        player?.stop()
        player = nil
        episode = nil
        isPlaying = false
        position = 0
        duration = 0
        stopTicking()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    func seek(to seconds: TimeInterval) {
        guard let player else { return }
        let clamped = min(max(0, seconds), player.duration)
        player.currentTime = clamped
        position = clamped
        persist()
        refreshNowPlaying()
    }

    func skipForward() { seek(to: position + Self.skipInterval) }
    func skipBack() { seek(to: position - Self.skipInterval) }

    func cycleRate() {
        let rates = Self.rates
        let next = rates.firstIndex(of: rate).map { rates[($0 + 1) % rates.count] }
        rate = next ?? rates[0]
    }

    /// Called when a row's file is evicted while it is the loaded episode.
    func stopIfPlaying(fileName: String) {
        guard episode?.fileName == fileName else { return }
        stop()
    }

    // MARK: - Position

    /// Write the current position down. Cheap, and called often on purpose.
    private func persist() {
        guard let episode, let player else { return }
        AudioLibrary.recordPosition(
            player.currentTime,
            fileName: episode.fileName,
            defaults: defaults
        )
    }

    private func startTicking() {
        stopTicking()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        // .common, or the timer stalls while a list is being dragged — which
        // on a train is exactly when someone is scrolling for the next episode.
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicking() {
        ticker?.invalidate()
        ticker = nil
    }

    @MainActor
    private func tick() {
        guard let player else { return }
        position = player.currentTime
        duration = player.duration

        if !player.isPlaying && isPlaying {
            // Ran to the end. Clear the position so the next tap starts at the
            // top rather than at the final second.
            if let episode, AudioLibrary.isFinished(position: position, duration: duration) {
                AudioLibrary.clearPosition(fileName: episode.fileName, defaults: defaults)
            }
            isPlaying = false
            stopTicking()
            refreshNowPlaying()
            return
        }
        persist()
    }

    // MARK: - Session and lock screen

    private func activateSession() throws {
        let session = AVAudioSession.sharedInstance()
        // .playback keeps sound coming with the screen locked and, unlike
        // .ambient, does not go silent on the ring/silent switch — a commuter
        // with headphones in has usually left that switch on silent.
        // .spokenAudio is what makes a podcast duck for navigation prompts
        // instead of being talked over.
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
    }

    private func wireRemoteCommands() {
        guard !remoteCommandsWired else { return }
        remoteCommandsWired = true

        let centre = MPRemoteCommandCenter.shared()
        centre.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        centre.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        centre.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        centre.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        centre.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipForward() }
            return .success
        }
        centre.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        centre.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipBack() }
            return .success
        }
        centre.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }
    }

    private func refreshNowPlaying() {
        guard let episode else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: episode.title,
            MPMediaItemPropertyAlbumTitle: "CFA Level 3 — reading notes",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0,
        ]
    }
}
