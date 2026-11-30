import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(ClaudeGrader.self) private var grader
    @Environment(ContentLoader.self) private var content
    @Environment(PracticeBuilderPreference.self) private var practicePref
    @Environment(\.modelContext) private var modelContext
    @Query private var attempts: [Attempt]
    @Query private var cards: [ReviewCard]
    @Query private var sessions: [Session]
    @Query private var dayCompletions: [DayCompletion]
    @Query private var losStudyStatuses: [LOSStudyStatus]
    @Query private var flashcardProgress: [FlashcardProgress]
    @Query private var blockResults: [ScheduleBlockResult]

    @State private var exportURL: URL?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var importSummary: String?
    @State private var showResetConfirm = false
    @State private var showClearAttemptsConfirm = false
    @State private var resetSummary: String?
    @State private var syncSummary: String?

    var body: some View {
        List {
            Section {
                Picker("Grader model", selection: Bindable(grader).selectedModel) {
                    ForEach(GraderModel.allCases) { model in
                        Text(model.displayName).tag(model)
                    }
                }
            } header: {
                Text("Grading")
            } footer: {
                Text("Essay grading runs through your private proxy. Model choice trades speed against depth of feedback.")
            }

            Section {
                Picker("New questions per day", selection: Bindable(practicePref).dailyNewLimit) {
                    ForEach(ReviewQueue.newLimitOptions, id: \.self) { limit in
                        Text(limit == 0 ? "Off" : "\(limit)").tag(limit)
                    }
                }
                LabeledContent("Introduced today") {
                    Text("\(ReviewQueue.introducedToday(attempts: attempts))/\(practicePref.dailyNewLimit)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Picker("New cards per day", selection: Bindable(practicePref).dailyNewFlashcardLimit) {
                    ForEach(FlashcardQueue.newLimitOptions, id: \.self) { limit in
                        Text(limit == 0 ? "Off" : "\(limit)").tag(limit)
                    }
                }
            } header: {
                Text("Review")
            } footer: {
                Text(newPerDayFooter)
            }

            Section {
                Button {
                    exportData()
                } label: {
                    Label("Export progress", systemImage: "square.and.arrow.up")
                }
                Button {
                    showImporter = true
                } label: {
                    Label("Import progress", systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("Backups")
            } footer: {
                Text(importSummary ?? "Attempts, review schedule, sessions, and LOS states export as one JSON file. Import merges — newer data wins, nothing is deleted.")
            }

            Section {
                Button {
                    syncNow()
                } label: {
                    Label("Sync now", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(!syncAvailable)
            } header: {
                Text("iCloud sync")
            } footer: {
                Text(syncFooter)
            }

            Section {
                Button(role: .destructive) {
                    showClearAttemptsConfirm = true
                } label: {
                    Label("Clear quiz attempts", systemImage: "arrow.counterclockwise")
                }
                // ReviewCards are seeded for every question at launch, so
                // including them here left both buttons permanently enabled —
                // and a confirmed erase then reported "0 records".
                .disabled(!ResetScope.hasQuizHistory(attempts: attempts, sessions: sessions))

                Button(role: .destructive) {
                    showResetConfirm = true
                } label: {
                    Label("Erase all progress", systemImage: "trash")
                }
                // Flashcard rows are seeded like ReviewCards, so only a RATED
                // one counts as progress worth erasing. Without this a
                // Cards-only user found both buttons permanently disabled.
                .disabled(!ResetScope.hasAnyProgress(
                    attempts: attempts,
                    sessions: sessions,
                    dayCompletions: dayCompletions,
                    losStatuses: losStudyStatuses,
                    flashcards: flashcardProgress,
                    blockResults: blockResults
                ))
            } header: {
                Text("Reset")
            } footer: {
                Text(resetSummary ?? "“Clear quiz attempts” wipes your attempt history, sessions, and review schedule but keeps LOS study checkmarks and plan check-offs. “Erase all progress” removes everything for a clean slate. Both are permanent — export a backup first if unsure.")
            }

            Section("About") {
                LabeledContent(
                    "Version",
                    value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"))"
                )
                NavigationLink {
                    ContentStatsView()
                } label: {
                    Label("Content stats", systemImage: "books.vertical")
                }
            }

            Section {
                Text("Study shows Notes or Cards, not both. Switching halves starts that half fresh so a screen reader never finds two of everything. An in-progress sitting hides the Notes/Cards switcher so it cannot dump the sitting.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Accessibility")
            }
        }
        .navigationTitle("Settings")
        .onAppear {
            GraderConfig.purgeLegacyAPIKey()
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportURL.map { ExportDocument(url: $0) },
            contentType: .json,
            defaultFilename: "cfal3-export"
        ) { _ in
            exportURL = nil
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json]
        ) { result in
            if case .success(let url) = result { importData(from: url) }
        }
        .confirmationDialog(
            "Erase all progress?",
            isPresented: $showResetConfirm,
            titleVisibility: .visible
        ) {
            Button("Erase everything", role: .destructive) { resetAllProgress() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes all attempts, the review schedule, sessions, LOS states, and plan check-offs. It cannot be undone.")
        }
        .confirmationDialog(
            "Clear quiz attempts?",
            isPresented: $showClearAttemptsConfirm,
            titleVisibility: .visible
        ) {
            Button("Clear attempts", role: .destructive) { clearQuizAttempts() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes your quiz attempts, sessions, and review schedule. Your LOS study checkmarks and plan check-offs are kept. It cannot be undone.")
        }
    }

    /// Explains what the limit does and, when the chosen pace cannot finish
    /// the remaining material before exam day, says so with the rate needed.
    private var newPerDayFooter: String {
        let base = "Questions you've already answered come back on schedule and are never limited. This caps how many brand-new ones enter a review session each day; questions you answer in Practice count toward the same number."
        // Must match ReviewQueue's definition of "seen", or this warning
        // contradicts the count on Home. Attempts count even when
        // totalAttempts is still 0 (grading dismissed backwards).
        let attempted = Set(attempts.map(\.questionId))
        let notStarted = cards.filter {
            $0.totalAttempts == 0 && !attempted.contains($0.questionId)
        }.count
        let days = Formatting.daysUntilExam()
        guard notStarted > 0, days > 0 else { return base }

        let needed = Int(ceil(Double(notStarted) / Double(days)))
        guard practicePref.dailyNewLimit < needed else { return base }
        return base + "\n\nAt this rate you won't reach all \(notStarted.formatted()) unseen questions before the exam — that needs about \(needed)/day over \(days) days."
    }

    /// Clears quiz history only — attempts, sessions, and the (attempt-derived)
    /// review schedule — while preserving LOS study states and plan check-offs.
    private func clearQuizAttempts() {
        // ReviewCards are excluded from the count, not from the delete: one is
        // seeded per question at launch, so counting them would report ~3,164
        // "quiz records" to someone who answered three questions.
        let removed = attempts.count + sessions.count
        for item in attempts { modelContext.delete(item) }
        for item in sessions { modelContext.delete(item) }
        for item in cards { modelContext.delete(item) }
        do {
            try modelContext.save()
            // Re-seed immediately: bootstrapReviewCards only runs once per
            // launch, so without this the app reads "All caught up" over an
            // untouched corpus until the user quits and reopens it.
            content.bootstrapReviewCards(context: modelContext)
            resetSummary = "Cleared \(removed) quiz records. LOS study progress and plan are untouched."
        } catch {
            modelContext.rollback()
            resetSummary = "Clear failed: \(error.localizedDescription)"
        }
    }

    private func resetAllProgress() {
        // Same as above: seeded scheduling rows are erased but not counted —
        // for flashcards that means only the rated ones are user progress.
        let ratedCards = flashcardProgress.filter { $0.totalAttempts > 0 }.count
        let removed = attempts.count + sessions.count
            + dayCompletions.count + losStudyStatuses.count + ratedCards
            + blockResults.count
        for item in attempts { modelContext.delete(item) }
        for item in cards { modelContext.delete(item) }
        for item in sessions { modelContext.delete(item) }
        for item in dayCompletions { modelContext.delete(item) }
        for item in losStudyStatuses { modelContext.delete(item) }
        // "Erase all progress" promises a clean slate; leaving every seeded
        // flashcard schedule in place made that promise false.
        for item in flashcardProgress { modelContext.delete(item) }
        // Counted as well as deleted, unlike the seeded rows above: every one
        // of these was typed in by hand, so they are the user progress the
        // tally is supposed to be about.
        for item in blockResults { modelContext.delete(item) }
        do {
            try modelContext.save()
            content.bootstrapReviewCards(context: modelContext)
            content.bootstrapFlashcardProgress(context: modelContext)
            resetSummary = "Erased \(removed) records. Progress is back to a clean slate."
        } catch {
            modelContext.rollback()
            resetSummary = "Reset failed: \(error.localizedDescription)"
        }
    }

    private func exportData() {
        let payload = ProgressBackup.payload(
            attempts: attempts,
            cards: cards,
            sessions: sessions,
            losStudyStatuses: losStudyStatuses,
            dayCompletions: dayCompletions,
            flashcardProgress: flashcardProgress,
            blockResults: blockResults
        )
        do {
            exportURL = try ProgressBackup.write(payload)
            showExporter = true
        } catch {
            importSummary = "Export failed: \(error.localizedDescription)"
        }
    }

    private func importData(from url: URL) {
        do {
            let needsAccess = url.startAccessingSecurityScopedResource()
            defer { if needsAccess { url.stopAccessingSecurityScopedResource() } }
            let payload = try ProgressBackup.decode(from: url)
            let summary = try ProgressImporter.apply(
                payload,
                context: modelContext,
                content: content,
                attempts: attempts,
                cards: cards,
                sessions: sessions,
                losStudyStatuses: losStudyStatuses,
                dayCompletions: dayCompletions,
                flashcardProgress: flashcardProgress,
                blockResults: blockResults
            )
            importSummary = summary.description
        } catch {
            modelContext.rollback()
            importSummary = "Import failed: \(error.localizedDescription)"
        }
    }

    /// True only when iCloud Drive is actually usable. Nil container means
    /// the capability is missing or the user is signed out, and sync being
    /// off is a normal state rather than an error to report.
    private var syncAvailable: Bool { ProgressSync.documentsURL() != nil }

    private var syncFooter: String {
        if let syncSummary { return syncSummary }
        guard syncAvailable else {
            return "Turn on iCloud Drive to keep a current copy of your progress in iCloud and pick up the other device's on launch."
        }
        guard let last = ProgressSync.lastExport(defaults: UITestMode.defaults) else {
            return "Each device writes its own file and reads the others when the app opens. Nothing has been written from this device yet."
        }
        return "This device last wrote \(last.formatted(date: .abbreviated, time: .shortened)). Each device keeps its own file and reads the others when the app opens."
    }

    /// The same two steps the app runs at launch, on demand: read the other
    /// devices, then rewrite this one's file so it reflects the merge.
    private func syncNow() {
        let applied = ProgressSync.applyPeersIfNewer(
            context: modelContext,
            content: content,
            defaults: UITestMode.defaults
        )
        let wrote = ProgressSync.exportIfStale(
            context: modelContext,
            defaults: UITestMode.defaults,
            force: true
        )
        let changes = applied.values.reduce(into: ProgressImportSummary()) { total, one in
            total.inserted += one.inserted
            total.updated += one.updated
            total.skipped += one.skipped
        }
        if applied.isEmpty {
            syncSummary = wrote
                ? "Nothing new from other devices. This device's file was rewritten."
                : "Nothing new from other devices, and this device's file could not be written."
        } else {
            let peers = applied.count == 1 ? "1 device" : "\(applied.count) devices"
            syncSummary = "Merged from \(peers): \(changes.inserted) new, \(changes.updated) updated, \(changes.skipped) skipped."
        }
    }
}
