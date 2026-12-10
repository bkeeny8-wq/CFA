import SwiftUI
import SwiftData

/// The Progress tab, top to bottom:
///
/// 1. Readiness hero: the exam-weighted number, how it moved week by week,
///    and the countdowns.
/// 2. Questions left in each bank, and whether the pace finishes the app's.
/// 3. Weekly trend: accuracy and volume, as two charts on one time axis.
/// 4. Quiz history: every sitting, in-app and recorded, with its misses.
/// 5. By book: one aligned table of accuracy, its 4-week change, what is left
///    and the LOS, with a drill on every reading.
struct ProgressDashboardView: View {
    @Environment(ContentLoader.self) private var content
    @Environment(PracticeBuilderPreference.self) private var practicePref
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Query(sort: \Attempt.timestamp, order: .reverse) private var attempts: [Attempt]
    @Query private var cards: [ReviewCard]
    @Query private var blockResults: [ScheduleBlockResult]
    @Query(sort: \Session.startedAt, order: .reverse) private var sessions: [Session]

    @State private var appOnly = false
    @State private var range: TrendRange = .eightWeeks

    var body: some View {
        let model = ProgressDashboardModel.make(
            content: content,
            attempts: attempts,
            cards: cards,
            blockResults: blockResults,
            sessions: sessions,
            appOnly: appOnly,
            range: range,
            reviewPlan: ReviewQueue.plan(
                cards: cards,
                attempts: attempts,
                dailyNewLimit: practicePref.dailyNewLimit,
                isEligible: ReviewQueue.eligibility(content: content, typeFilter: practicePref.typeFilter)
            )
        )
        let regular = horizontalSizeClass == .regular

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(regular: regular)
                ProgressReadySection(model: model)
                if regular {
                    HStack(alignment: .top, spacing: 16) {
                        ProgressQuestionsLeftSection(model: model)
                        ProgressTrendSection(model: model)
                    }
                } else {
                    ProgressQuestionsLeftSection(model: model)
                    ProgressTrendSection(model: model)
                }
                ProgressQuizHistorySection(sittings: model.sittings)
                ProgressBooksSection(books: model.books, attemptedIDs: model.attemptedIDs)
                errorBreakdownCard
            }
            .padding(regular ? 24 : 16)
        }
        .background(Theme.paper)
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier("progress.dashboard")
    }

    @ViewBuilder
    private func header(regular: Bool) -> some View {
        let pickers = HStack(spacing: 12) {
            Picker("Sources", selection: $appOnly) {
                Text("All sources").tag(false)
                Text("App only").tag(true)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityIdentifier("progress.sourceFilter")
            Picker("Time range", selection: $range) {
                ForEach(TrendRange.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityIdentifier("progress.range")
        }
        let title = Text("Progress")
            .font(Theme.serif(.largeTitle, weight: .semibold))
            .foregroundStyle(Theme.ink)
        if regular {
            HStack(alignment: .center) {
                title
                Spacer()
                pickers
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                title
                pickers
            }
        }
    }

    /// Where graded points have been going, by cause.
    ///
    /// Held back until enough misses carry a cause to say something. With a
    /// handful tagged, the bars describe the tagging, not the mistakes.
    @ViewBuilder
    private var errorBreakdownCard: some View {
        let rows = ProgressStats.errorBreakdown(attempts: attempts)
        let total = rows.reduce(0) { $0 + $1.count }
        if total >= ProgressDashboardModel.errorBreakdownMinimum {
            let largest = rows.first?.count ?? 1
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Where points go")
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                    Text("\(total.formatted()) graded misses, by the main cause the grader gave.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.dust)
                }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(row.type.label)
                                .font(.subheadline)
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            Text(row.count.formatted())
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(Theme.dust)
                        }
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Theme.pine.opacity(0.75))
                                .frame(width: max(6, geo.size.width * CGFloat(row.count) / CGFloat(largest)))
                        }
                        .frame(height: 6)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.type.label): \(row.count)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cfaCard()
            .accessibilityIdentifier("progress.errorBreakdown")
        }
    }
}

/// Everything the sections show, computed once per render.
struct ProgressDashboardModel {
    static let errorBreakdownMinimum = 20

    let readiness: Readiness
    let trend: Double?
    let weeks: [WeeklyAccuracy]
    let essay: (earned: Int, possible: Int, rate: Double?)
    let mix: [SourceVolume]
    let pace: BankPace
    let nextMock: Milestone?
    let daysToExam: Int
    let dueReviews: Int
    let studyNext: [StudyNextRow]
    let notStartedReadings: Int
    let books: [BookProgressRow]
    let readingNames: [String: String]
    /// Questions answered at least once, so drills can lead with unseen ones.
    let attemptedIDs: Set<String>
    let readinessTrend: [ReadinessPoint]
    let sittings: [QuizSitting]
    let sourcesLeft: [SourceLeft]
    let appOnly: Bool

    func name(_ readingID: String) -> String {
        readingNames[readingID] ?? readingID
    }

    static func make(
        content: ContentLoader,
        attempts: [Attempt],
        cards: [ReviewCard],
        blockResults: [ScheduleBlockResult],
        sessions: [Session] = [],
        appOnly: Bool = false,
        range: TrendRange = .eightWeeks,
        reviewPlan: ReviewQueue.Plan,
        now: Date = .now
    ) -> ProgressDashboardModel {
        let readingMap = ReadinessSamples.readingByQuestion(content: content)
        // History on content that has left the app (the two institutional case
        // studies, 8 December 2026) stays stored but stops counting anywhere
        // on this tab.
        let live = ReadinessSamples.current(attempts, readingByQuestion: readingMap)
        // "App only" drops the recorded Meldrum, CFAI and EOC sittings from
        // every number on the tab.
        let recordedRows = appOnly ? [] : blockResults
        let external = ReadinessSamples.current(
            ReadinessSamples.fromBlockResults(recordedRows),
            knownReadings: ReadinessSamples.knownReadings(content: content)
        )
        let appLatest = ReadinessSamples.fromAttempts(live, readingByQuestion: readingMap, latestOnly: true)
        let appAll = ReadinessSamples.fromAttempts(live, readingByQuestion: readingMap, latestOnly: false)
        let current = appLatest + external
        let scores = ReadinessStats.readingScores(current)
        let weekCount = range.weeks(firstAnswer: live.map(\.timestamp).min(), now: now)
        let weeks = ReadinessStats.weeklyAccuracy(appAll + external, weeks: weekCount, now: now)
        let areaByReading = ReadinessSamples.areaByReading(content: content)
        let readiness = ReadinessStats.readiness(scores, areaForReading: areaByReading)

        // The headline number as it stood at a past moment: latest try per
        // app question before the cutoff, plus sittings recorded before it.
        let samplesAsOf: (Date) -> [ScoredSample] = { cutoff in
            ReadinessSamples.fromAttempts(
                live.filter { $0.timestamp < cutoff }, readingByQuestion: readingMap, latestOnly: true
            ) + external.filter { $0.date < cutoff }
        }
        let readinessTrend = ProgressHistory.readinessTrend(
            weekStarts: ProgressHistory.weekStarts(weeks: weekCount, now: now),
            areaForReading: areaByReading,
            now: now,
            samplesAsOf: samplesAsOf
        )
        let changeCutoff = Calendar.current.date(byAdding: .day, value: -ProgressHistory.changeWindowDays, to: now) ?? now
        let previousScores = ReadinessStats.readingScores(samplesAsOf(changeCutoff))
        let previousReadiness = ReadinessStats.readiness(previousScores, areaForReading: areaByReading)
        var previousAreaRates: [String: Double] = [:]
        for area in previousReadiness.areas {
            if let rate = area.rate { previousAreaRates[area.areaID] = rate }
        }
        var previousReadingRates: [String: Double] = [:]
        for score in previousScores {
            if let rate = score.rate { previousReadingRates[score.readingID] = rate }
        }

        // Quiz history: in-app sessions joined to their answers, then the
        // recorded sittings from the other banks.
        let attemptByID = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let appSessions: [ProgressHistory.AppSession] = sessions.map { session in
            ProgressHistory.AppSession(
                id: session.id.uuidString,
                date: session.endedAt ?? session.startedAt,
                title: session.filterDescription.isEmpty ? "Practice" : session.filterDescription,
                answers: session.attemptIds.compactMap { attemptByID[$0] }.map {
                    ProgressHistory.SessionAnswer(questionID: $0.questionId, correct: $0.wasCorrect, seconds: $0.durationSeconds)
                }
            )
        }
        let known = ReadinessSamples.knownReadings(content: content)
        let recorded: [ProgressHistory.RecordedSitting] = recordedRows.compactMap { row in
            guard let source = ReadinessStats.externalSource(raw: row.source, label: row.blockLabel) else { return nil }
            if let reading = row.readingID, !known.contains(reading) { return nil }
            return ProgressHistory.RecordedSitting(
                id: row.key,
                date: ReadinessStats.date(fromKey: row.dateKey) ?? row.recordedAt,
                title: row.blockLabel,
                source: source,
                attempted: row.questionsAttempted,
                correct: row.questionsCorrect,
                ranOutOfTime: row.ranOutOfTime
            )
        }

        // Typical time per app question over the last four weeks of MC answers.
        let recentDurations = live
            .filter { $0.wasCorrect != nil && $0.timestamp >= changeCutoff }
            .map(\.durationSeconds)
        let firstSeen = ProgressOverview.firstSeen(live.map { (questionID: $0.questionId, date: $0.timestamp) })
        let mix = ReadinessStats.sourceMix(current, appAvailable: content.totalBankAndDrillQuestions)
        let coverage = ProgressStats.losCoverage(content: content, attempts: live)

        var names: [String: String] = [:]
        for area in coverage {
            for reading in area.readings {
                names[reading.readingID] = displayName(reading, content: content)
            }
        }
        for score in scores where names[score.readingID] == nil {
            if let match = content.reading(id: score.readingID) {
                names[score.readingID] = StudyDisplay.readingShortTitle(match.reading, content: content)
            }
        }

        var bookCoverage: [String: (covered: Int, total: Int)] = [:]
        for topic in ProgressStats.topicProgress(content: content, attempts: live, cards: cards) {
            let id = ProgressStats.canonicalTopicID(topic.topicID)
            let running = bookCoverage[id] ?? (covered: 0, total: 0)
            bookCoverage[id] = (covered: running.covered + topic.attempted, total: running.total + topic.total)
        }

        var mocks: [(date: Date, label: String)] = []
        for day in content.schedule?.days ?? [] {
            guard let date = day.parsedDate else { continue }
            for block in day.blocks where block.kind == .mock {
                mocks.append((date: date, label: block.label))
            }
        }

        return ProgressDashboardModel(
            readiness: readiness,
            trend: ReadinessStats.trendDelta(weeks),
            weeks: weeks,
            essay: ReadinessStats.essayRate(current),
            mix: mix,
            pace: ProgressOverview.bankPace(
                firstSeen: firstSeen,
                totalQuestions: content.totalBankAndDrillQuestions,
                now: now
            ),
            nextMock: ProgressOverview.nextMilestone(mocks),
            daysToExam: Formatting.daysUntilExam(),
            dueReviews: reviewPlan.dueCount,
            studyNext: ProgressOverview.studyNext(scores: scores, coverage: coverage),
            notStartedReadings: ProgressOverview.notStartedCount(scores: scores, coverage: coverage),
            books: ProgressHistory.withPrevious(
                ProgressOverview.bookRows(
                    readiness: readiness,
                    scores: scores,
                    coverage: coverage,
                    bookCoverage: bookCoverage,
                    readingName: { names[$0.readingID] ?? $0.readingName }
                ),
                areaRates: previousAreaRates,
                readingRates: previousReadingRates
            ),
            readingNames: names,
            attemptedIDs: Set(live.map(\.questionId)),
            readinessTrend: readinessTrend,
            sittings: ProgressHistory.sittings(app: appSessions, recorded: recorded),
            sourcesLeft: ProgressHistory.sourcesLeft(
                mix: mix,
                appDone: firstSeen.count,
                appTotal: content.totalBankAndDrillQuestions,
                appSecondsPerQuestion: ProgressHistory.medianSeconds(recentDurations)
            ),
            appOnly: appOnly
        )
    }

    /// Ethics readings are standards, so they go by their numeral and title
    /// ("III. Duties to Clients"); everything else by its short note title.
    private static func displayName(_ reading: LOSReadingCoverage, content: ContentLoader) -> String {
        if let prefix = LOS.ethicsPipLabel(for: reading.readingID) {
            return prefix
        }
        if reading.readingID == "code_and_standards"
            || reading.readingID.contains("code_of_ethics")
            || reading.readingName.lowercased().contains("code of ethics") {
            return "Code of Ethics"
        }
        if reading.readingID.contains("application_of_code") {
            return "Application of the Code"
        }
        if reading.readingID.contains("asset_manager") {
            return "Asset Manager Code"
        }
        if let match = content.reading(id: reading.readingID) {
            return StudyDisplay.readingShortTitle(match.reading, content: content)
        }
        return reading.readingName
    }
}

/// Starting a drill from any of the sections.
enum ProgressDrill {
    /// A reading's drills, or its case questions when it has none (the two
    /// case-study readings have no drills on purpose).
    static func readingIDs(_ readingID: String, content: ContentLoader) -> [String] {
        let drills = content.drillBundle(forReading: readingID)?.drills.flatMap(\.questions).map(\.id) ?? []
        return drills.isEmpty ? content.caseQuestionIDs(forReading: readingID) : drills
    }

    /// Drills for one LOS, falling back to case questions tagged on it.
    static func losIDs(_ losID: String, content: ContentLoader) -> [String] {
        let drills = content.drills(forLOS: losID).map(\.id)
        return drills.isEmpty ? content.questions(matchingLOS: [losID]) : drills
    }

    /// Unseen questions first, so "drill this" moves coverage as well as
    /// accuracy, then the rest shuffled.
    static func session(_ ids: [String], attempted: Set<String>, size: Int = 20) -> [String] {
        let fresh = ids.filter { !attempted.contains($0) }.shuffled()
        let seen = ids.filter { attempted.contains($0) }.shuffled()
        return Array((fresh + seen).prefix(size))
    }
}
