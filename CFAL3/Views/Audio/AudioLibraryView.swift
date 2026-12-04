import SwiftUI
import UniformTypeIdentifiers

/// The commute episodes: what exists, what is on the device, and a player.
///
/// Every episode in iCloud lists here whether or not its bytes are local, so
/// the page is a catalogue first and a download manager second. That is the
/// shape the request had — see them all, fetch what you need, give the space
/// back — and it is also what iCloud Drive natively does, so there is no
/// queue, no retry logic and no progress bookkeeping in this app.
struct AudioLibraryView: View {
    @Environment(ContentLoader.self) private var content
    @Environment(AudioPlayer.self) private var player

    @State private var episodes: [AudioLibrary.Episode] = []
    @State private var folder: URL?
    @State private var showImporter = false
    @State private var notice: String?
    /// The episode whose trash button was tapped, while the choice between
    /// clearing the download and deleting it everywhere is on screen.
    @State private var pendingRemoval: AudioLibrary.Episode?
    /// Redrawn on a timer while anything is mid-download, because iCloud
    /// reports progress through resource values rather than a callback.
    @State private var refreshToken = 0

    private var readingTitles: [String] {
        content.readingNotesBundle?.readings.map(\.title) ?? []
    }

    private var downloading: Bool {
        episodes.contains { $0.state == .downloading }
    }

    private var residentCount: Int { episodes.filter(\.isDownloaded).count }

    private var residentBytes: Int64 {
        episodes.compactMap(\.bytes).reduce(0, +)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                // Under the header, not after the list: with a full library
                // the bottom of the list is off screen, and a remove that
                // reports nowhere visible reads as a remove that did nothing.
                if let notice {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(Theme.dust)
                        .accessibilityIdentifier("audio.notice")
                }

                if folder == nil {
                    unavailable
                } else if episodes.isEmpty {
                    empty
                } else {
                    if let episode = player.episode {
                        nowPlaying(episode)
                    }
                    list
                }

            }
            .padding(20)
        }
        .daybookPaper()
        .toolbar(.hidden, for: .navigationBar)
        .task(id: refreshToken) { reload() }
        .task(id: downloading) {
            // Only poll while something is actually transferring.
            while downloading, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                reload()
            }
        }
        .confirmationDialog(
            pendingRemoval?.title ?? "",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { episode in
            if episode.isDownloaded {
                Button("Remove download (keep in iCloud)") { remove(episode) }
            }
            Button("Delete from all devices", role: .destructive) { delete(episode) }
            Button("Cancel", role: .cancel) {}
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: true
        ) { result in
            importPicked(result)
        }
    }

    // MARK: - Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Audio")
                    .font(Theme.serif(.largeTitle, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                // Always reachable while there is a folder to import into.
                // It used to live only in the empty state, so the first
                // import hid the way to do a second one.
                if folder != nil {
                    importButton
                }
            }
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(Theme.dust)
        }
        .accessibilityIdentifier("audio.header")
    }

    private var importButton: some View {
        Button {
            showImporter = true
        } label: {
            Label("Import audio", systemImage: "square.and.arrow.down")
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.pine)
        .accessibilityIdentifier("audio.import")
    }

    private var subtitle: String {
        guard !episodes.isEmpty else {
            return "Episodes made from the reading notes, kept in iCloud Drive."
        }
        let size = AudioLibrary.sizeLabel(residentBytes)
        let onDevice = size.map { "\(residentCount) on this device, \($0)" }
            ?? "\(residentCount) on this device"
        return "\(episodes.count) episodes — \(onDevice)."
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("iCloud Drive is off")
                .font(.headline)
                .foregroundStyle(Theme.ink)
            Text("Episodes live in this app's iCloud folder so every device can see them without storing them. Turn on iCloud Drive in Settings to use the library.")
                .font(.subheadline)
                .foregroundStyle(Theme.dust)
        }
        .cfaCard()
        .accessibilityIdentifier("audio.unavailable")
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No episodes yet")
                .font(.headline)
                .foregroundStyle(Theme.ink)
            Text("Put .m4a files in the CFA L3 → Audio folder in iCloud Drive, or use Import audio above. Name each one after the .txt it was made from — \"01-…\" — and it will show that reading's title.")
                .font(.subheadline)
                .foregroundStyle(Theme.dust)
        }
        .cfaCard()
        .accessibilityIdentifier("audio.empty")
    }

    private func nowPlaying(_ episode: AudioLibrary.Episode) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(episode.title)
                .font(.headline)
                .foregroundStyle(Theme.ink)
                .accessibilityIdentifier("audio.nowplaying.title")

            if player.duration > 0 {
                Slider(
                    value: Binding(
                        get: { player.position },
                        set: { player.seek(to: $0) }
                    ),
                    in: 0...player.duration
                )
                .tint(Theme.pine)
                .accessibilityIdentifier("audio.scrubber")

                HStack {
                    Text(AudioLibrary.timeLabel(player.position))
                    Spacer()
                    Text("−\(AudioLibrary.timeLabel(max(0, player.duration - player.position)))")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.dust)
            }

            HStack(spacing: 26) {
                Button { player.skipBack() } label: {
                    Image(systemName: "gobackward.15")
                }
                .accessibilityLabel("Back 15 seconds")

                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 44))
                }
                .accessibilityIdentifier("audio.playpause")
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                Button { player.skipForward() } label: {
                    Image(systemName: "goforward.15")
                }
                .accessibilityLabel("Forward 15 seconds")

                Spacer()

                Button { player.cycleRate() } label: {
                    Text(rateLabel)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
                .accessibilityIdentifier("audio.rate")
                .accessibilityLabel("Playback speed \(rateLabel)")
            }
            .font(.title3)
            .foregroundStyle(Theme.pine)
            .buttonStyle(.plain)

            if let failure = player.failure {
                Text(failure)
                    .font(.footnote)
                    .foregroundStyle(Theme.copper)
            }
        }
        .cfaCard()
        .accessibilityIdentifier("audio.nowplaying")
    }

    private var rateLabel: String {
        player.rate == 1 ? "1×" : String(format: "%.2g×", player.rate)
    }

    private var list: some View {
        ParchmentGroup {
            ForEach(episodes) { episode in
                row(episode)
                if episode.id != episodes.last?.id {
                    Divider().overlay(Theme.dust.opacity(0.18))
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ episode: AudioLibrary.Episode) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(episode.title)
                    .font(.body)
                    .foregroundStyle(playing(episode) ? Theme.pine : Theme.ink)
                Text(detail(episode))
                    .font(.caption)
                    .foregroundStyle(Theme.dust)
            }
            Spacer(minLength: 8)
            trailing(episode)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        // Deliberately NOT `.accessibilityElement(children: .combine)`: merging
        // the row would fold its play and remove buttons into one label and
        // leave them unreachable to VoiceOver, which is the audience most
        // likely to be using this tab.
        .accessibilityIdentifier("audio.episode.\(episode.fileName)")
    }

    private func playing(_ episode: AudioLibrary.Episode) -> Bool {
        player.episode?.fileName == episode.fileName
    }

    /// The second line carries whichever fact matters in that state: progress
    /// while fetching, size once resident, where you left off if anywhere.
    private func detail(_ episode: AudioLibrary.Episode) -> String {
        switch episode.state {
        case .downloading:
            return "Downloading…"
        case .notDownloaded:
            return "In iCloud"
        case .downloaded:
            var parts: [String] = []
            if let size = AudioLibrary.sizeLabel(episode.bytes) { parts.append(size) }
            let saved = AudioLibrary.savedPosition(
                fileName: episode.fileName,
                defaults: UITestMode.defaults
            )
            if saved > AudioLibrary.resumeFloor {
                parts.append("resumes at \(AudioLibrary.timeLabel(saved))")
            }
            return parts.isEmpty ? "On this device" : parts.joined(separator: " · ")
        }
    }

    @ViewBuilder
    private func trailing(_ episode: AudioLibrary.Episode) -> some View {
        switch episode.state {
        case .downloading:
            ProgressView().controlSize(.small)
        case .notDownloaded:
            HStack(spacing: 14) {
                Button {
                    AudioLibrary.download(episode.url)
                    reload()
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .font(.title3)
                }
                .foregroundStyle(Theme.pine)
                .accessibilityLabel("Download \(episode.title)")

                trashButton(episode)
            }
            .buttonStyle(.plain)
        case .downloaded:
            HStack(spacing: 14) {
                Button { player.play(episode) } label: {
                    Image(systemName: playing(episode) && player.isPlaying
                          ? "pause.fill" : "play.fill")
                        .font(.subheadline)
                }
                .accessibilityLabel(playing(episode) && player.isPlaying
                                    ? "Pause \(episode.title)" : "Play \(episode.title)")

                trashButton(episode)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.pine)
        }
    }

    private func trashButton(_ episode: AudioLibrary.Episode) -> some View {
        Button { pendingRemoval = episode } label: {
            Image(systemName: "trash")
                .font(.subheadline)
        }
        .foregroundStyle(Theme.copper)
        .accessibilityLabel("Remove or delete \(episode.title)")
        .accessibilityIdentifier("audio.trash.\(episode.fileName)")
    }

    // MARK: - Actions

    private func reload() {
        folder = AudioLibrary.folderURL()
        episodes = AudioLibrary.episodes(folder: folder, readingTitles: readingTitles)
    }

    /// "Remove download" gives the space back and keeps the episode listed.
    /// It is an eviction, not a delete. iCloud evicts asynchronously, and a
    /// file it has not finished uploading cannot be evicted at all, so the
    /// row is re-read a moment later and a refusal is said out loud.
    private func remove(_ episode: AudioLibrary.Episode) {
        player.stopIfPlaying(fileName: episode.fileName)
        if AudioLibrary.evict(episode.url) {
            notice = "\(episode.title) removed from this device. Still in iCloud."
        } else {
            notice = "Could not remove \(episode.title) yet. If it was just added, iCloud may still be uploading it."
        }
        reloadSoon()
    }

    /// Deletes the file from iCloud, so it goes from every device.
    private func delete(_ episode: AudioLibrary.Episode) {
        player.stopIfPlaying(fileName: episode.fileName)
        if AudioLibrary.delete(episode.url) {
            AudioLibrary.clearPosition(fileName: episode.fileName, defaults: UITestMode.defaults)
            notice = "\(episode.title) deleted."
        } else {
            notice = "Could not delete \(episode.title)."
        }
        reloadSoon()
    }

    private func reloadSoon() {
        reload()
        Task {
            try? await Task.sleep(for: .seconds(1))
            reload()
        }
    }

    private func importPicked(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            notice = "Import failed: \(error.localizedDescription)"
        case .success(let urls):
            var added = 0
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    _ = try AudioLibrary.importEpisode(from: url, folder: folder)
                    added += 1
                } catch {
                    notice = "Could not import \(url.lastPathComponent): \(error.localizedDescription)"
                }
            }
            if added > 0 {
                notice = added == 1 ? "1 episode imported." : "\(added) episodes imported."
            }
            reload()
        }
    }
}
