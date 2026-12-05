import SwiftUI
import SwiftData

struct SessionRunnerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(StudySessionCoordinator.self) private var sessionCoordinator
    @Environment(ContentLoader.self) private var content
    @Query private var attempts: [Attempt]
    @Query private var cards: [ReviewCard]

    @State private var showSummary = false
    /// The session this runner was opened for. There is one coordinator for
    /// the whole app, so starting a session from another tab replaces it —
    /// and this runner, still on screen, would silently begin showing the new
    /// session's questions under the old title. Close instead.
    @State private var openedSessionID: UUID?

    var body: some View {
        Group {
            if showSummary || sessionCoordinator.isPastLastQuestion {
                sessionSummary
            } else if let questionID = sessionCoordinator.currentQuestionID {
                attemptView(for: questionID)
                    .id(questionID)
            } else {
                ContentUnavailableView(
                    "This sitting is empty",
                    systemImage: "tray",
                    description: Text("Go back and start a review, practice, or drill session.")
                )
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            if !showSummary && !sessionCoordinator.isPastLastQuestion {
                sittingChrome
            } else {
                sittingChromeEnded
            }
        }
        .background(Theme.paper)
        .hidesStudySelector()
        .onChange(of: sessionCoordinator.currentIndex) { _, newValue in
            if newValue >= sessionCoordinator.questionIDs.count {
                showSummary = true
            }
        }
        .onAppear {
            if openedSessionID == nil { openedSessionID = sessionCoordinator.sessionID }
            if sessionCoordinator.currentIndex >= sessionCoordinator.questionIDs.count,
               !sessionCoordinator.questionIDs.isEmpty {
                showSummary = true
            }
        }
        .onChange(of: sessionCoordinator.sessionID) { _, newValue in
            guard let openedSessionID, openedSessionID != newValue else { return }
            dismiss()
        }
        // Keep the session's row current as you go, so leaving by any route
        // still records the sitting. "Save & exit" was the only writer.
        .onChange(of: sessionCoordinator.completedAttemptIDs.count) { _, _ in
            sessionCoordinator.persist(into: modelContext)
        }
        .onChange(of: sessionCoordinator.skippedQuestionIDs.count) { _, _ in
            sessionCoordinator.persist(into: modelContext)
        }
    }

    @ViewBuilder
    private func attemptView(for questionID: String) -> some View {
        let progress = (
            current: sessionCoordinator.currentIndex + 1,
            total: sessionCoordinator.questionIDs.count
        )
        if content.question(id: questionID) != nil {
            let caseID = content.context(for: questionID)?.caseId
            QuestionAttemptView(
                questionID: questionID,
                standalone: false,
                sessionProgress: progress,
                vignetteExpansion: caseID.map { id in
                    Binding(
                        get: { sessionCoordinator.vignetteExpanded(for: id) },
                        set: { sessionCoordinator.setVignetteExpanded($0, for: id) }
                    )
                }
            )
        } else if let drill = content.drillQuestion(id: questionID) {
            LOSDrillAttemptView(
                drill: drill,
                standalone: false,
                sessionProgress: progress
            )
        } else {
            MissingSittingItemView(
                title: "Question missing",
                description: "This item isn't in the current build. Skip & flag to keep the sitting going."
            )
        }
    }

    private var sessionSummary: some View {
        SessionDebriefList(
            debrief: debrief,
            skippedCount: sessionCoordinator.skippedQuestionIDs.count,
            reviewItems: reviewItems,
            modeLine: sessionCoordinator.filterDescription,
            onRetry: (debrief.canRetry || !sessionCoordinator.skippedQuestionIDs.isEmpty) ? retryMissed : nil,
            doneTitle: "Save & exit",
            onDone: {
                saveSession()
                sessionCoordinator.finish()
                dismiss()
            }
        )
    }

    private var debrief: SessionDebrief {
        SessionDebrief.snapshot(rows: debriefRows)
    }

    private var debriefRows: [SessionDebrief.Row] {
        answeredRows.map(\.row)
    }

    private var answeredRows: [(attemptID: UUID, row: SessionDebrief.Row)] {
        let byID = Dictionary(uniqueKeysWithValues: attempts.map { ($0.id, $0) })
        return sessionCoordinator.completedAttemptIDs.compactMap { id in
            byID[id].map { (attemptID: id, row: SessionDebrief.row(attempt: $0, content: content)) }
        }
    }

    private var reviewItems: [SessionReviewItem] {
        SessionReviewItem.build(
            questionIDs: sessionCoordinator.questionIDs,
            answered: answeredRows,
            skippedIDs: sessionCoordinator.skippedQuestionIDs,
            skippedLabels: skippedLabels,
            missedIDs: debrief.missedIDs,
            flaggedIDs: Set(cards.filter(\.flaggedForReview).map(\.questionId))
        )
    }

    private var skippedLabels: [String] {
        SessionDebrief.skippedLabels(
            ids: sessionCoordinator.skippedQuestionIDs,
            content: content
        )
    }

    private func retryMissed() {
        var ids = debrief.missedIDs
        for id in sessionCoordinator.skippedQuestionIDs where !ids.contains(id) {
            ids.append(id)
        }
        guard !ids.isEmpty else { return }
        saveSession()
        let next = UUID()
        openedSessionID = next
        sessionCoordinator.retryMissed(questionIDs: ids, sessionID: next)
        showSummary = false
    }

    private func saveSession() {
        sessionCoordinator.persist(into: modelContext)
    }

    private var sittingChrome: some View {
        let progressCurrent = min(sessionCoordinator.currentIndex + 1, max(sessionCoordinator.questionIDs.count, 1))
        let progressTotal = sessionCoordinator.questionIDs.count
        let questionID = sessionCoordinator.currentQuestionID
        let caseID = questionID.flatMap { content.context(for: $0)?.caseId }
        let isDrill = questionID.flatMap { content.drillQuestion(id: $0) } != nil
        let flagged = cards.contains { $0.questionId == questionID && $0.flaggedForReview }
        return SittingTopBar(
            title: sittingTitle(isDrill: isDrill, caseID: caseID),
            progressCurrent: progressCurrent,
            progressTotal: progressTotal,
            showDots: caseID != nil,
            hideStem: caseID.map { id in
                Binding(
                    get: { !sessionCoordinator.vignetteExpanded(for: id) },
                    set: { sessionCoordinator.setVignetteExpanded(!$0, for: id) }
                )
            },
            flagged: flagged,
            onFlag: { toggleFlag() },
            onEnd: endSitting,
            clock: nil
        )
    }

    private var sittingChromeEnded: some View {
        SittingTopBar(
            title: "Debrief",
            progressCurrent: sessionCoordinator.questionIDs.count,
            progressTotal: max(sessionCoordinator.questionIDs.count, 1),
            showDots: false,
            hideStem: nil,
            flagged: false,
            onFlag: nil,
            onEnd: endSitting,
            clock: nil
        )
    }

    private func sittingTitle(isDrill: Bool, caseID: String?) -> String {
        if isDrill {
            return "Drill · \(sessionCoordinator.currentIndex + 1) of \(sessionCoordinator.questionIDs.count)"
        }
        if let caseID, let study = content.caseStudy(id: caseID) {
            return study.title
        }
        return sessionCoordinator.filterDescription
    }

    private func toggleFlag() {
        guard let questionID = sessionCoordinator.currentQuestionID else { return }
        if let question = content.question(id: questionID),
           let ctx = content.context(for: questionID) {
            AttemptHost.setFlagged(
                !(cards.first { $0.questionId == questionID }?.flaggedForReview ?? false),
                questionId: questionID,
                caseId: ctx.caseId,
                topicId: ctx.topicId,
                readingIds: question.primaryReadingIDs,
                losIds: question.candidateLOS,
                existing: cards.first { $0.questionId == questionID },
                context: modelContext
            )
        } else if let drill = content.drillQuestion(id: questionID) {
            AttemptHost.setFlagged(
                !(cards.first { $0.questionId == questionID }?.flaggedForReview ?? false),
                questionId: questionID,
                caseId: DrillAttemptContext.caseId(readingID: drill.readingID),
                topicId: drill.areaID,
                readingIds: [drill.readingID],
                losIds: [drill.primaryLOS],
                existing: cards.first { $0.questionId == questionID },
                context: modelContext
            )
        }
    }

    private func endSitting() {
        saveSession()
        sessionCoordinator.finish()
        dismiss()
    }
}

struct SessionDebriefList: View {
    let debrief: SessionDebrief
    var skippedCount: Int = 0
    /// Every answered or skipped question in the sitting, in order.
    var reviewItems: [SessionReviewItem] = []
    let modeLine: String
    var onRetry: (() -> Void)?
    var doneTitle: String
    var onDone: () -> Void

    @State private var filter: SessionReviewFilter = .all
    @State private var reviewing: SessionReviewSelection?

    private var visibleItems: [SessionReviewItem] {
        filter.apply(reviewItems)
    }

    var body: some View {
        List {
            Section {
                Text(debrief.scoreLine)
                if skippedCount > 0 {
                    Text("\(skippedCount) skipped & flagged")
                }
                Text(debrief.paceLine)
                Text("Mode: \(modeLine)")
            } header: {
                Text("Session debrief")
                    .accessibilityAddTraits(.isHeader)
            }
            if !reviewItems.isEmpty {
                Section {
                    Picker("Show", selection: $filter) {
                        ForEach(SessionReviewFilter.allCases) { option in
                            Text(filterTitle(option)).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("debrief.filter")

                    if visibleItems.isEmpty {
                        Text(emptyText)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                            Button {
                                reviewing = SessionReviewSelection(
                                    questionIDs: visibleItems.map(\.questionID),
                                    startIndex: index
                                )
                            } label: {
                                SessionReviewRow(item: item)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("debrief.item.\(item.position)")
                        }
                    }
                } header: {
                    Text("Questions")
                        .accessibilityAddTraits(.isHeader)
                } footer: {
                    Text("Tap a question to see your answer, the correct answer and the explanation. Skipped questions open so you can answer them now.")
                }
            }
            Section {
                if let onRetry, debrief.canRetry || skippedCount > 0 {
                    let retryCount = debrief.missedIDs.count + skippedCount
                    Button(retryTitle(missed: debrief.missedIDs.count, skipped: skippedCount, total: retryCount)) {
                        onRetry()
                    }
                }
                Button(doneTitle, action: onDone)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
            }
        }
        .sheet(item: $reviewing) { selection in
            SessionReviewSheet(
                questionIDs: selection.questionIDs,
                index: selection.startIndex
            )
        }
    }

    private func filterTitle(_ option: SessionReviewFilter) -> String {
        if option == .all { return option.rawValue }
        let count = option.apply(reviewItems).count
        return count > 0 ? "\(option.rawValue) \(count)" : option.rawValue
    }

    private var emptyText: String {
        switch filter {
        case .all: return "No questions answered or skipped."
        case .missed: return "Nothing missed in this sitting."
        case .skipped: return "Nothing skipped in this sitting."
        case .flagged: return "Nothing flagged in this sitting."
        }
    }

    private func retryTitle(missed: Int, skipped: Int, total: Int) -> String {
        if skipped > 0 && missed == 0 {
            return "Retry skipped (\(skipped))"
        }
        if skipped > 0 {
            return "Retry missed & skipped (\(total))"
        }
        return "Retry missed (\(missed))"
    }
}

/// Which list the review sheet steps through, and where it starts.
struct SessionReviewSelection: Identifiable {
    let id = UUID()
    let questionIDs: [String]
    let startIndex: Int
}

private struct SessionReviewRow: View {
    let item: SessionReviewItem

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.label)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                Text("#\(item.position) · \(item.statusText)")
                    .font(.caption)
                    .foregroundStyle(tint)
            }
            Spacer(minLength: 4)
            if item.isFlagged {
                Image(systemName: "flag.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.warning)
                    .accessibilityLabel("Flagged")
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch item.status {
        case .correct: return "checkmark.circle.fill"
        case .incorrect: return "xmark.circle.fill"
        case .essay: return item.isMissed ? "exclamationmark.circle.fill" : "star.circle.fill"
        case .ungraded: return "circle.dashed"
        case .skipped: return "arrow.uturn.forward.circle"
        }
    }

    private var tint: Color {
        switch item.status {
        case .correct: return Theme.success
        case .incorrect: return Theme.danger
        case .essay: return item.isMissed ? Theme.danger : Theme.success
        case .ungraded: return .secondary
        case .skipped: return Theme.warning
        }
    }
}

/// Look back through a finished sitting one question at a time. An answered
/// question shows the result read-only; a skipped one opens the question so
/// it can be answered, and once checked it turns into its review in place.
struct SessionReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ContentLoader.self) private var content
    @Environment(StudySessionCoordinator.self) private var sessionCoordinator
    @Query private var attempts: [Attempt]

    let questionIDs: [String]
    @State var index: Int

    private var questionID: String? {
        questionIDs.indices.contains(index) ? questionIDs[index] : nil
    }

    /// The answer this sitting recorded for the question, if any. Looked up
    /// live, so a skipped question answered from here flips to its review.
    private func sittingAttempt(for questionID: String) -> Attempt? {
        let ids = Set(sessionCoordinator.completedAttemptIDs)
        return attempts
            .filter { ids.contains($0.id) && $0.questionId == questionID }
            .max { $0.timestamp < $1.timestamp }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let questionID {
                    page(for: questionID)
                } else {
                    ContentUnavailableView("Nothing to review", systemImage: "tray")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("review.close")
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        index -= 1
                    } label: {
                        Label("Previous", systemImage: "chevron.left")
                    }
                    .disabled(index <= 0)
                    .accessibilityIdentifier("review.previous")
                    Spacer()
                    Text("\(index + 1) of \(questionIDs.count)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        index += 1
                    } label: {
                        Label("Next", systemImage: "chevron.right")
                    }
                    .disabled(index >= questionIDs.count - 1)
                    .accessibilityIdentifier("review.next")
                }
            }
        }
        .tint(Theme.pine)
    }

    @ViewBuilder
    private func page(for questionID: String) -> some View {
        let attempt = sittingAttempt(for: questionID)
        Group {
            if let attempt, let question = content.question(id: questionID) {
                GradingResultView(
                    attempt: attempt,
                    question: question,
                    caseStudy: content.context(for: questionID)
                        .flatMap { content.caseStudy(id: $0.caseId) },
                    standalone: true,
                    reviewOnly: true
                )
            } else if let attempt, let drill = content.drillQuestion(id: questionID) {
                GradingResultView(
                    attempt: attempt,
                    question: drill.asQuestion,
                    caseStudy: nil,
                    standalone: true,
                    reviewOnly: true
                )
            } else if content.question(id: questionID) != nil {
                QuestionAttemptView(questionID: questionID, standalone: true)
            } else if let drill = content.drillQuestion(id: questionID) {
                LOSDrillAttemptView(drill: drill, standalone: true)
            } else {
                ContentUnavailableView(
                    "Question missing",
                    systemImage: "questionmark.circle",
                    description: Text("This item isn't in the current build.")
                )
            }
        }
        // A new page per question, and a fresh one when a skipped question
        // gets its answer.
        .id("\(questionID)#\(attempt?.id.uuidString ?? "open")")
    }
}

/// An ID in the sitting that is not in this build. Skip keeps the session
/// moving instead of trapping the candidate on a dead screen.
struct MissingSittingItemView: View {
    @Environment(StudySessionCoordinator.self) private var sessionCoordinator
    let title: String
    let description: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "questionmark.circle")
        } description: {
            Text(description)
        } actions: {
            if sessionCoordinator.isActive {
                Button(AttemptHost.skipTitle) {
                    _ = sessionCoordinator.skipCurrent()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("attempt.skip")
            }
        }
        .readableContentWidth()
        .padding()
    }
}
