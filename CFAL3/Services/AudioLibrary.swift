import Foundation

/// The commute episodes: audio made from the reading notes, kept in iCloud
/// Drive and pulled down one at a time.
///
/// There is no server here, and deliberately so. The notes are derived from
/// CFA Institute curriculum material, so hosting the audio anywhere public is
/// not an option. What exists instead is the app's own iCloud container — the
/// one ProgressSync already writes to — and iCloud Drive's own on-demand
/// download and eviction. Drop the files into the Audio folder from a Mac, or
/// import them from the Files app, and every device sees all of them as
/// listings while storing only the ones asked for.
///
/// That is the whole feature: iCloud does the transfer, this decides what to
/// show, what a file is called, and where playback resumes.
enum AudioLibrary {

    /// Subfolder of the ubiquity container's Documents. ProgressSync keeps its
    /// own JSON directly in Documents, so audio gets a folder to itself rather
    /// than interleaving 27 episodes with the progress files.
    static let folderName = "Audio"

    /// What counts as an episode. NotebookLM hands back .m4a; the rest are
    /// here because a file that plays should not be invisible for having been
    /// converted.
    static let fileExtensions: Set<String> = ["m4a", "mp3", "wav", "aac", "mp4", "m4b"]

    // MARK: - Where the files live

    /// The Audio folder, created if missing. Nil whenever iCloud is
    /// unavailable, which callers must treat as "no library" rather than an
    /// error — the same contract ProgressSync.documentsURL() has.
    static func folderURL(fileManager: FileManager = .default) -> URL? {
        guard let documents = ProgressSync.documentsURL(fileManager: fileManager) else {
            return nil
        }
        let folder = documents.appendingPathComponent(folderName, isDirectory: true)
        if !fileManager.fileExists(atPath: folder.path) {
            try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return folder
    }

    // MARK: - Names

    /// Mirrors `slug()` in scripts/export_reading_notes.py, which is what named
    /// the .txt files these episodes were made from. Python lowercases, then
    /// replaces every run of non-`[a-z0-9]` with a single hyphen and strips
    /// hyphens from both ends — so an em dash, a comma and a space in a row
    /// collapse to one hyphen, and an accented letter becomes one too.
    static func slug(_ text: String) -> String {
        var out = ""
        var pendingDash = false
        for character in text.lowercased() {
            if character.isASCII && (character.isLetter || character.isNumber) {
                if pendingDash && !out.isEmpty { out.append("-") }
                pendingDash = false
                out.append(character)
            } else {
                pendingDash = true
            }
        }
        return out
    }

    /// The export script truncates the slug, so a title only ever matches its
    /// file on the first 60 characters.
    static let slugLimit = 60

    /// Splits "07-rebalancing-and-trading.m4a" into (7, "rebalancing-and-trading").
    ///
    /// The number is the curriculum position the export script assigned, and it
    /// is the only ordering available: a file dropped in by hand has no other
    /// claim to a place in the syllabus. A file without one still lists, after
    /// the numbered ones.
    static func parse(fileName: String) -> (index: Int?, slug: String) {
        let stem = (fileName as NSString).deletingPathExtension
        guard let dash = stem.firstIndex(of: "-") else { return (nil, stem) }
        let head = String(stem[stem.startIndex..<dash])
        guard !head.isEmpty, head.allSatisfy(\.isNumber), let index = Int(head) else {
            return (nil, stem)
        }
        return (index, String(stem[stem.index(after: dash)...]))
    }

    /// What to call an episode in the list.
    ///
    /// Preference order is deliberate. A slug that matches a real reading gets
    /// that reading's title, with its capitals and punctuation intact. Failing
    /// that the slug is turned back into words, which is why renaming a
    /// download to match its .txt is worth doing but not required — an
    /// arbitrary name still reads as something rather than disappearing.
    static func displayTitle(fileName: String, readingTitles: [String]) -> String {
        let parsed = parse(fileName: fileName)
        guard !parsed.slug.isEmpty else { return fileName }

        for title in readingTitles where String(slug(title).prefix(slugLimit)) == parsed.slug {
            return title
        }
        let words = parsed.slug.replacingOccurrences(of: "-", with: " ")
        guard let first = words.first else { return fileName }
        return first.uppercased() + words.dropFirst()
    }

    // MARK: - Listing

    enum DownloadState: Equatable {
        case notDownloaded
        /// No percentage: iOS only reports one through an NSMetadataQuery,
        /// and a spinner says the same thing for far less machinery.
        case downloading
        case downloaded
    }

    struct Episode: Identifiable, Equatable {
        let fileName: String
        let url: URL
        let title: String
        let index: Int?
        /// Size on disk once resident; nil while the file is only a listing,
        /// because an undownloaded item reports no useful size.
        let bytes: Int64?
        let state: DownloadState

        var id: String { fileName }
        var isDownloaded: Bool { state == .downloaded }
    }

    /// Everything in the Audio folder, in curriculum order.
    ///
    /// Reads the ubiquitous resource values rather than asking whether a file
    /// exists: in a ubiquity container every episode "exists" as a listing
    /// whether or not its bytes are local, which is the property this whole
    /// feature is built on.
    static func episodes(
        folder: URL?,
        readingTitles: [String],
        fileManager: FileManager = .default
    ) -> [Episode] {
        guard let folder else { return [] }
        let keys: [URLResourceKey] = [
            .ubiquitousItemDownloadingStatusKey,
            .ubiquitousItemIsDownloadingKey,
            .fileSizeKey,
        ]
        guard let names = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let found: [Episode] = names.compactMap { url in
            guard fileExtensions.contains(url.pathExtension.lowercased()) else { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            // Read the transfer keys out of `allValues` rather than through
            // typed properties: not every ubiquitous key is surfaced as one,
            // and a missing property is a build error where a missing
            // dictionary entry is simply "no progress reported".
            let raw = values?.allValues ?? [:]
            let downloaded = ProgressSync.isDownloaded(url)
            let state: DownloadState
            if downloaded {
                state = .downloaded
            } else if raw[.ubiquitousItemIsDownloadingKey] as? Bool == true {
                state = .downloading
            } else {
                state = .notDownloaded
            }
            let name = url.lastPathComponent
            return Episode(
                fileName: name,
                url: url,
                title: displayTitle(fileName: name, readingTitles: readingTitles),
                index: parse(fileName: name).index,
                bytes: downloaded ? values?.fileSize.map(Int64.init) : nil,
                state: state
            )
        }
        return sorted(found)
    }

    /// Numbered episodes in curriculum order, then anything unnumbered by name.
    /// A hand-dropped file sorts last rather than ahead of reading 1.
    static func sorted(_ episodes: [Episode]) -> [Episode] {
        episodes.sorted { lhs, rhs in
            switch (lhs.index, rhs.index) {
            case let (l?, r?) where l != r: return l < r
            case (.some, .none): return true
            case (.none, .some): return false
            default:
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
        }
    }

    // MARK: - Transfer

    /// Ask iCloud for the bytes. Returns false only when the request itself
    /// could not be made; a true result means downloading started, not that it
    /// finished, and the list reflects progress as it arrives.
    @discardableResult
    static func download(_ url: URL, fileManager: FileManager = .default) -> Bool {
        do {
            try fileManager.startDownloadingUbiquitousItem(at: url)
            return true
        } catch {
            return false
        }
    }

    /// Give the space back, keeping the episode in the listing.
    ///
    /// `evictUbiquitousItem` is the whole reason this feature can offer
    /// "remove" without meaning "delete": the file stays in iCloud and in the
    /// list, and only the local copy goes. Deleting the item would take it off
    /// every device, which is not what a commuter clearing space is asking for.
    @discardableResult
    static func evict(_ url: URL, fileManager: FileManager = .default) -> Bool {
        do {
            try fileManager.evictUbiquitousItem(at: url)
            return true
        } catch {
            return false
        }
    }

    /// Delete the episode everywhere: off this device, out of iCloud and off
    /// every other device. Coordinated, because the file lives in a ubiquity
    /// container and iCloud may be reading it at the same moment.
    @discardableResult
    static func delete(_ url: URL, fileManager: FileManager = .default) -> Bool {
        var coordinationError: NSError?
        var removed = false
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: .forDeleting, error: &coordinationError
        ) { target in
            removed = (try? fileManager.removeItem(at: target)) != nil
        }
        return coordinationError == nil && removed
    }

    /// Copy a file picked from Files into the library. Returns the new URL.
    ///
    /// Needed because the container may not be visible in Finder on every
    /// setup — see docs/audio_overviews.md — so there has to be a route that
    /// does not depend on dragging files in from a Mac.
    static func importEpisode(
        from source: URL,
        folder: URL?,
        fileManager: FileManager = .default
    ) throws -> URL {
        guard let folder else {
            throw CocoaError(.fileNoSuchFile)
        }
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: source, to: destination)
        return destination
    }

    // MARK: - Resuming

    private static func positionKey(_ fileName: String) -> String {
        "audio.position.\(fileName)"
    }

    static func savedPosition(fileName: String, defaults: UserDefaults) -> TimeInterval {
        defaults.double(forKey: positionKey(fileName))
    }

    static func recordPosition(
        _ position: TimeInterval,
        fileName: String,
        defaults: UserDefaults
    ) {
        defaults.set(position, forKey: positionKey(fileName))
    }

    static func clearPosition(fileName: String, defaults: UserDefaults) {
        defaults.removeObject(forKey: positionKey(fileName))
    }

    /// How close to the end counts as done.
    static let finishedThreshold: TimeInterval = 30

    /// Not worth resuming a position this early — it is a tap, not a session.
    static let resumeFloor: TimeInterval = 15

    /// A couple of seconds of overlap, so a sentence interrupted by a station
    /// announcement starts again rather than mid-word.
    static let resumeRewind: TimeInterval = 3

    static func isFinished(position: TimeInterval, duration: TimeInterval) -> Bool {
        guard duration > 0 else { return false }
        return position >= duration - finishedThreshold
    }

    /// Where pressing play should start.
    ///
    /// Three cases, and the third is the one that matters on a commute: a
    /// barely-started episode begins at the top, a finished one begins again
    /// rather than replaying its last half-minute forever, and anything in
    /// between picks up a few seconds before where it stopped.
    static func resumePoint(saved: TimeInterval, duration: TimeInterval) -> TimeInterval {
        guard saved > resumeFloor else { return 0 }
        if isFinished(position: saved, duration: duration) { return 0 }
        return max(0, saved - resumeRewind)
    }

    // MARK: - Formatting

    /// "4:05" under an hour, "1:23:45" over it. Minutes are not zero-padded in
    /// the short form and are in the long one, which is how every player does
    /// it and therefore what reads as a duration rather than a number.
    static func timeLabel(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60)
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }

    static func sizeLabel(_ bytes: Int64?) -> String? {
        guard let bytes, bytes > 0 else { return nil }
        let units = ["bytes", "KB", "MB", "GB"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return unit <= 1
            ? "\(Int(value.rounded())) \(units[unit])"
            : String(format: "%.1f %@", value, units[unit])
    }
}
