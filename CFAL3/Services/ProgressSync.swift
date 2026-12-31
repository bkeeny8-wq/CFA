import Foundation
import SwiftData

/// Keeps a fresh progress export in iCloud Drive, and picks up the exports
/// other devices leave there, so a second device does not re-serve questions
/// the first one already answered.
///
/// This is deliberately NOT CloudKit sync. SwiftData can sync a store through
/// CloudKit, but CloudKit forbids `@Attribute(.unique)`, and all seven models
/// here carry one. Five of those are natural keys -- `cardId`, `questionId`,
/// `losId`, `dateKey`, `key` -- so dropping the constraint would let two
/// offline devices each insert a row for the same logical card, and every one
/// of the 38 insert sites and 27 single-row lookups in the app would have to
/// learn to merge duplicates. The merge semantics are the hard part: two
/// divergent SM-2 states for one card have no automatically correct answer.
///
/// `ProgressBackup` plus `ProgressMerge` already solve that problem carefully
/// for manual import, and they key off the unique constraints rather than
/// fighting them. This type just automates moving the file, which gets the
/// benefit at a fraction of the risk and needs no schema change.
///
/// What it is NOT: a scheduled job. iOS has no cron. `BGAppRefreshTask` is
/// opportunistic -- the system decides whether and when, and it never fires
/// after a force-quit -- so a file written "daily" cannot be promised. Export
/// runs at launch when the last one has gone stale, and `ProgressAutoExport`
/// rewrites the file shortly after each answer, so what is in iCloud follows
/// the sitting rather than the last time the app happened to be relaunched.
enum ProgressSync {

    // MARK: - Decisions
    //
    // Pure functions over dates, kept separate from any file IO so the rules
    // can be tested without iCloud, a container, or a device.

    /// The hour, local time, the daily export is aimed at: early afternoon,
    /// away from the morning drills and the evening sitting. Nothing fires AT
    /// this hour -- iOS has no cron -- it is the point after which the next
    /// foreground writes the day's file.
    static let exportAnchorHour = 13

    /// The backstop: however the anchor falls, a file this old is rewritten.
    ///
    /// Without it, an export anchored at midday would leave everything after
    /// it stranded until the next day -- an evening on the iPad would not
    /// reach the phone the following morning, which is the whole point of the
    /// feature. The anchor gives a predictable daily write; this keeps the
    /// rest of the day honest.
    static let exportInterval: TimeInterval = 12 * 60 * 60

    /// Export when nothing has been written yet, when the day's anchor has
    /// passed and the last write predates it, or when the last write has aged
    /// past the backstop.
    static func shouldExport(
        lastExport: Date?,
        now: Date,
        anchorHour: Int = exportAnchorHour,
        backstop: TimeInterval = exportInterval,
        calendar: Calendar = .current
    ) -> Bool {
        guard let lastExport else { return true }
        if now.timeIntervalSince(lastExport) >= backstop { return true }
        guard let anchor = calendar.date(
            bySettingHour: anchorHour, minute: 0, second: 0, of: now
        ) else {
            return false
        }
        return now >= anchor && lastExport < anchor
    }

    /// Import a peer's file when it carries progress newer than whatever was
    /// last taken from that peer.
    ///
    /// Strictly greater-than, not `>=`. Re-importing a file already applied
    /// is not harmless: it is pure work, it would re-report every row as
    /// "updated" on every launch, and it is the same `>=`-over-equal-dates
    /// mistake `ProgressMerge` was written to undo.
    static func shouldImport(remoteExportedAt: Date, lastImported: Date?) -> Bool {
        guard let lastImported else { return true }
        return remoteExportedAt > lastImported
    }

    // MARK: - Device identity
    //
    // One file per device rather than one shared file. Two devices writing the
    // same name would clobber each other, and the loser's progress would be
    // gone rather than merged.

    private static let deviceIDKey = "progressSync.deviceID"

    /// A stable id for this install, minted on first use.
    ///
    /// A UUID rather than the device's name: reading `UIDevice.current.name`
    /// would be friendlier in the Files app, but nothing in this project
    /// imports UIKit and a sync file name is not worth being the first thing
    /// that does. Settings shows the id so the file is still identifiable.
    static func deviceID(defaults: UserDefaults) -> String {
        if let existing = defaults.string(forKey: deviceIDKey), !existing.isEmpty {
            return existing
        }
        let minted = String(UUID().uuidString.prefix(8)).lowercased()
        defaults.set(minted, forKey: deviceIDKey)
        return minted
    }

    static let filePrefix = "cfal3-progress-"
    static let fileExtension = "json"

    static func fileName(for deviceID: String) -> String {
        "\(filePrefix)\(deviceID).\(fileExtension)"
    }

    /// The device that wrote a file, or nil if the name is not one of ours.
    static func deviceID(fromFileName name: String) -> String? {
        guard name.hasPrefix(filePrefix), name.hasSuffix(".\(fileExtension)") else { return nil }
        let id = name.dropFirst(filePrefix.count).dropLast(fileExtension.count + 1)
        return id.isEmpty ? nil : String(id)
    }

    // MARK: - Recorded state

    private static let lastExportKey = "progressSync.lastExportAt"
    private static func lastImportKey(peer: String) -> String {
        "progressSync.lastImportAt.\(peer)"
    }

    static func lastExport(defaults: UserDefaults) -> Date? {
        defaults.object(forKey: lastExportKey) as? Date
    }

    static func recordExport(at date: Date, defaults: UserDefaults) {
        defaults.set(date, forKey: lastExportKey)
    }

    /// Tracked per peer, so picking up the iPad's file does not make the app
    /// think it has already seen a laptop's.
    static func lastImport(peer: String, defaults: UserDefaults) -> Date? {
        defaults.object(forKey: lastImportKey(peer: peer)) as? Date
    }

    static func recordImport(peer: String, at date: Date, defaults: UserDefaults) {
        defaults.set(date, forKey: lastImportKey(peer: peer))
    }

    // MARK: - iCloud location

    /// The app's iCloud Drive Documents folder, or nil when iCloud is
    /// unavailable -- not signed in, disabled for the app, or the entitlement
    /// is missing. Every caller treats nil as "sync is off", never as an
    /// error, because that is the normal state until the capability is added
    /// in Xcode.
    static func documentsURL(fileManager: FileManager = .default) -> URL? {
        guard let container = fileManager.url(forUbiquityContainerIdentifier: nil) else {
            return nil
        }
        return container.appendingPathComponent("Documents", isDirectory: true)
    }

    // MARK: - Export

    /// Write this device's payload to iCloud Drive under its own name.
    ///
    /// Overwrites in place rather than accumulating timestamped files the way
    /// the manual export does: this one is a current-state mirror, and a
    /// folder filling with dated copies is a different feature.
    @discardableResult
    static func export(
        _ payload: ExportPayload,
        defaults: UserDefaults,
        fileManager: FileManager = .default
    ) throws -> URL? {
        guard let documents = documentsURL(fileManager: fileManager) else { return nil }
        if !fileManager.fileExists(atPath: documents.path) {
            try fileManager.createDirectory(at: documents, withIntermediateDirectories: true)
        }
        let url = documents.appendingPathComponent(fileName(for: deviceID(defaults: defaults)))
        let data = try JSONEncoder().encode(payload)
        try data.write(to: url, options: .atomic)
        recordExport(at: payload.exportedAt, defaults: defaults)
        return url
    }

    // MARK: - Peers

    /// Why a peer's file cannot be read yet, or the fact that it can.
    enum PeerStatus: Equatable {
        /// Downloaded and newer than anything taken from this peer before.
        case ready(peer: String, exportedAt: Date)
        /// In iCloud but not on this device yet. A download has been asked
        /// for; the next foreground will find it.
        case downloading(peer: String)
        /// Present and readable, but carries nothing newer than last time.
        case alreadyApplied(peer: String)
    }

    /// Every other device's export in the folder, this device's own excluded.
    static func peerFileURLs(
        defaults: UserDefaults,
        fileManager: FileManager = .default
    ) -> [URL] {
        guard let documents = documentsURL(fileManager: fileManager),
              let entries = try? fileManager.contentsOfDirectory(
                at: documents,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
              )
        else { return [] }
        let mine = deviceID(defaults: defaults)
        return entries.filter { url in
            guard let peer = deviceID(fromFileName: url.lastPathComponent) else { return false }
            return peer != mine
        }
    }

    /// Whether iCloud has finished bringing a file down. A file can be listed
    /// long before its contents exist locally, and `Data(contentsOf:)` on one
    /// that has not arrived fails -- so this is asked first rather than
    /// discovering it through a thrown error.
    static func isDownloaded(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
        guard let status = values?.ubiquitousItemDownloadingStatus else {
            // Not a ubiquitous item at all, e.g. a local file in a test.
            return true
        }
        return status == .current || status == .downloaded
    }

    /// Classify one peer file without applying it. Decoding happens here
    /// because `exportedAt` is inside the payload, which is the only honest
    /// source for how fresh the peer's progress is -- a file's modification
    /// date changes when iCloud moves it around.
    static func inspect(
        _ url: URL,
        defaults: UserDefaults,
        fileManager: FileManager = .default
    ) -> PeerStatus? {
        guard let peer = deviceID(fromFileName: url.lastPathComponent) else { return nil }
        guard isDownloaded(url) else {
            try? fileManager.startDownloadingUbiquitousItem(at: url)
            return .downloading(peer: peer)
        }
        guard let payload = try? ProgressBackup.decode(from: url) else { return nil }
        guard shouldImport(
            remoteExportedAt: payload.exportedAt,
            lastImported: lastImport(peer: peer, defaults: defaults)
        ) else {
            return .alreadyApplied(peer: peer)
        }
        return .ready(peer: peer, exportedAt: payload.exportedAt)
    }
}

// MARK: - Running an export

extension ProgressSync {

    /// Everything this device would export, read from the given context.
    static func currentPayload(context: ModelContext) throws -> ExportPayload {
        ProgressBackup.payload(
            attempts: try context.fetch(FetchDescriptor<Attempt>()),
            cards: try context.fetch(FetchDescriptor<ReviewCard>()),
            sessions: try context.fetch(FetchDescriptor<Session>()),
            losStudyStatuses: try context.fetch(FetchDescriptor<LOSStudyStatus>()),
            dayCompletions: try context.fetch(FetchDescriptor<DayCompletion>()),
            flashcardProgress: try context.fetch(FetchDescriptor<FlashcardProgress>()),
            blockResults: try context.fetch(FetchDescriptor<ScheduleBlockResult>())
        )
    }

    /// Gather everything and write this device's file, if the last one has
    /// gone stale.
    ///
    /// Errors are swallowed on purpose. This runs at launch behind the user's
    /// back, and a sync that cannot write -- no iCloud, no network, a full
    /// container -- must not interrupt a study session or surface an alert
    /// over the Plan tab. Settings shows the last successful export, so a
    /// silent failure is visible to anyone who looks, which is the right
    /// trade for a convenience feature.
    @MainActor
    @discardableResult
    static func exportIfStale(
        context: ModelContext,
        defaults: UserDefaults,
        now: Date = .now,
        force: Bool = false
    ) -> Bool {
        guard documentsURL() != nil else { return false }
        guard force || shouldExport(lastExport: lastExport(defaults: defaults), now: now) else {
            return false
        }
        do {
            let written = try export(currentPayload(context: context), defaults: defaults)
            return written != nil
        } catch {
            return false
        }
    }

    /// Apply every peer export that carries progress newer than the last one
    /// taken from that peer, and return what each one did.
    ///
    /// Run BEFORE `exportIfStale` at launch, so this device's own file
    /// reflects the merged state rather than shipping back a view of the
    /// world from before the peer's was read.
    ///
    /// A peer whose file is still downloading is left for next time; asking
    /// iCloud for it is all `inspect` can usefully do, since blocking a launch
    /// on a network fetch is worse than catching up an hour later.
    @MainActor
    @discardableResult
    static func applyPeersIfNewer(
        context: ModelContext,
        content: ContentLoader,
        defaults: UserDefaults
    ) -> [String: ProgressImportSummary] {
        var applied: [String: ProgressImportSummary] = [:]
        for url in peerFileURLs(defaults: defaults) {
            guard let status = inspect(url, defaults: defaults),
                  case .ready(let peer, let exportedAt) = status
            else { continue }
            do {
                let payload = try ProgressBackup.decode(from: url)
                let attempts = try context.fetch(FetchDescriptor<Attempt>())
                let cards = try context.fetch(FetchDescriptor<ReviewCard>())
                let sessions = try context.fetch(FetchDescriptor<Session>())
                let losStatuses = try context.fetch(FetchDescriptor<LOSStudyStatus>())
                let days = try context.fetch(FetchDescriptor<DayCompletion>())
                let flashcards = try context.fetch(FetchDescriptor<FlashcardProgress>())
                let blocks = try context.fetch(FetchDescriptor<ScheduleBlockResult>())
                let summary = try ProgressImporter.apply(
                    payload,
                    context: context,
                    content: content,
                    attempts: attempts,
                    cards: cards,
                    sessions: sessions,
                    losStudyStatuses: losStatuses,
                    dayCompletions: days,
                    flashcardProgress: flashcards,
                    blockResults: blocks
                )
                // Stamped with the payload's own `exportedAt`, not `.now`:
                // the question is how fresh the PEER's progress was, and a
                // local clock would make a slow device look up to date.
                recordImport(peer: peer, at: exportedAt, defaults: defaults)
                applied[peer] = summary
            } catch {
                context.rollback()
            }
        }
        return applied
    }
}

// MARK: - Exporting after an answer

/// Runs the latest of a burst of requests once things go quiet, or at once
/// when told to flush.
@MainActor
final class ExportDebouncer {
    private let delay: Duration
    private var task: Task<Void, Never>?
    private var action: (@MainActor () -> Void)?

    init(delay: Duration) { self.delay = delay }

    var isPending: Bool { action != nil }

    func schedule(_ action: @escaping @MainActor () -> Void) {
        self.action = action
        task?.cancel()
        task = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func flush() {
        task?.cancel()
        task = nil
        let due = action
        action = nil
        due?()
    }
}

/// Rewrites this device's iCloud file shortly after each answer.
///
/// The launch export alone left a whole day's answers off iCloud: an app that
/// stays in memory never relaunches, and nothing else wrote the file. Anything
/// reading that folder -- another device, or Claude on the Mac marking an
/// essay -- saw yesterday.
///
/// Reading the store, encoding and writing all happen on a serial background
/// queue with its own `ModelContext`. The file holds the full history, so
/// doing this on the main thread would hitch the next question. Serial also
/// means a newer file can never be overwritten by an older one.
@MainActor
enum ProgressAutoExport {
    /// Off until the app turns it on. It stays off under UI tests, and when
    /// the on-disk store failed to open: the app is then running on an empty
    /// temporary store, and exporting that would replace a good file.
    static var isEnabled = false

    private static let debouncer = ExportDebouncer(delay: .seconds(5))
    private static let queue = DispatchQueue(label: "com.brandonkeeny.CFAL3.auto-export", qos: .utility)

    /// Call after an answer has been saved. The background context reads the
    /// store, so unsaved changes would not be in the file.
    static func answerSaved(in context: ModelContext) {
        guard isEnabled else { return }
        let container = context.container
        let defaults = UITestMode.defaults
        debouncer.schedule {
            queue.async {
                // Swallowed for the reason `exportIfStale` gives: Settings
                // shows the last successful write.
                guard let payload = try? ProgressSync.currentPayload(
                    context: ModelContext(container)
                ) else { return }
                _ = try? ProgressSync.export(payload, defaults: defaults)
            }
        }
    }

    /// Finish any waiting or running export before iOS suspends the app.
    static func flush() {
        debouncer.flush()
        queue.sync {}
    }
}
