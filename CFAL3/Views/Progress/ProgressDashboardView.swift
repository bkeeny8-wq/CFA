import SwiftUI
import SwiftData

/// The Progress tab, in the order the questions come up:
///
/// 1. Am I ready? Readiness against the target, the trend, the next mock, the
///    exam, and whether the new-question pace finishes the bank in time.
/// 2. Study next. The weakest readings and untouched ones, one tap to drill.
/// 3. By book. One table joining accuracy, coverage and LOS dots, where the
///    old screen showed the same data three times in three places.
/// 4. History. Weekly volume and accuracy, and where the questions came from.
struct ProgressDashboardView: View {
    @Environment(ContentLoader.self) private var content
    @Environment(PracticeBuilderPreference.self) private var practicePref
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Query(sort: \Attempt.timestamp, order: .reverse) private var attempts: [Attempt]
    @Query private var cards: [ReviewCard]
    @Query private var blockResults: [ScheduleBlockResult]

    var body: some View {
        let model = ProgressDashboardModel.make(
            content: content,
            attempts: attempts,
            cards: cards,
            blockResults: blockResults,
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
                header
                ProgressReadySection(model: model)
                if regular {
                    HStack(alignment: .top, spacing: 16) {
                        ProgressStudyNextSection(model: model)
                        ProgressHistorySection(model: model)
                    }
                } else {
                    ProgressStudyNextSection(model: model)
                }
                ProgressBooksSection(books: model.books, attemptedIDs: model.attemptedIDs)
                if !regular {
                    ProgressHistorySection(model: model)
                }
                errorBreakdownCard
            }
            .padding(regular ? 24 : 16)
        }
        .background(Theme.paper)
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier("progress.dashboard")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Progress")
                .font(Theme.serif(.largeTitle, weight: .semibold))
                .foregroundStyle(Theme.ink)
            Text("Accuracy pools this app with the Meldrum, CFAI and EOC scores you record on plan blocks.")
                .font(.subheadline)
                .foregroundStyle(Theme.dust)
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

/// Everything the four sections show, computed once per render.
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

    func name(_ readingID: String) -> String {
        readingNames[readingID] ?? readingID
    }

    static func make(
        content: ContentLoader,
        attempts: [Attempt],
        cards: [ReviewCard],
        blockResults: [ScheduleBlockResult],
        reviewPlan: ReviewQueue.Plan
    ) -> ProgressDashboardModel {
        let readingMap = ReadinessSamples.readingByQuestion(content: content)
        // History on content that has left the app (the two institutional case
        // studies, 8 December 2026) stays stored but stops counting anywhere
        // on this tab.
        let live = ReadinessSamples.current(attempts, readingByQuestion: readingMap)
        let external = ReadinessSamples.current(
            ReadinessSamples.fromBlockResults(blockResults),
            knownReadings: ReadinessSamples.knownReadings(content: content)
        )
        let appLatest = ReadinessSamples.fromAttempts(live, readingByQuestion: readingMap, latestOnly: true)
        let appAll = ReadinessSamples.fromAttempts(live, readingByQuestion: readingMap, latestOnly: false)
        let current = appLatest + external
        let scores = ReadinessStats.readingScores(current)
        let weeks = ReadinessStats.weeklyAccuracy(appAll + external)
        let readiness = ReadinessStats.readiness(
            scores, areaForReading: ReadinessSamples.areaByReading(content: content)
        )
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
            mix: ReadinessStats.sourceMix(current, appAvailable: content.totalBankAndDrillQuestions),
            pace: ProgressOverview.bankPace(
                firstSeen: ProgressOverview.firstSeen(live.map { (questionID: $0.questionId, date: $0.timestamp) }),
                totalQuestions: content.totalBankAndDrillQuestions
            ),
            nextMock: ProgressOverview.nextMilestone(mocks),
            daysToExam: Formatting.daysUntilExam(),
            dueReviews: reviewPlan.dueCount,
            studyNext: ProgressOverview.studyNext(scores: scores, coverage: coverage),
            notStartedReadings: ProgressOverview.notStartedCount(scores: scores, coverage: coverage),
            books: ProgressOverview.bookRows(
                readiness: readiness,
                scores: scores,
                coverage: coverage,
                bookCoverage: bookCoverage,
                readingName: { names[$0.readingID] ?? $0.readingName }
            ),
            readingNames: names,
            attemptedIDs: Set(live.map(\.questionId))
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
