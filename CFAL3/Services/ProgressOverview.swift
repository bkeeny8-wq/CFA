import Foundation

/// The numbers behind the reorganized Progress tab: "am I ready", "what do I
/// study next" and the per-book table.
///
/// Like `ReadinessStats`, everything here takes plain values so it can be
/// tested without a model container or loaded content.

// MARK: - Pace through the unseen bank

/// New-question pace: what the last week actually did against what finishing
/// the unseen bank by `deadline` needs.
///
/// Replaces the old "Projected finish" tile, which divided the unseen count by
/// the daily-new SETTING. That number moved when the setting moved, not when
/// the studying did.
struct BankPace: Equatable {
    /// Distinct questions first answered in the window, per day.
    let recentPerDay: Double
    /// Days in the window the pace is measured over.
    let windowDays: Int
    let unseen: Int
    let deadline: Date
    /// Days from today to the deadline, today included. Zero once it passes.
    let daysLeft: Int

    /// Questions per day needed from today on. Nil when nothing is left, or
    /// the deadline has passed.
    var neededPerDay: Double? {
        guard unseen > 0, daysLeft > 0 else { return nil }
        return Double(unseen) / Double(daysLeft)
    }

    /// True when the recent pace keeps up with what is needed. Nothing left to
    /// do counts as on track.
    var isOnTrack: Bool {
        guard let needed = neededPerDay else { return unseen == 0 }
        return recentPerDay + 0.5 >= needed
    }
}

/// A dated event on the plan worth counting down to.
struct Milestone: Equatable {
    let label: String
    let date: Date
    let daysAway: Int
}

// MARK: - Per book

struct ReadingProgressRow: Identifiable, Equatable {
    let readingID: String
    let name: String
    /// Pooled MC accuracy, all sources, latest try per app question.
    let rate: Double?
    let mcAttempted: Int
    let sources: [QuestionSource]
    /// Distinct in-app questions answered, of those tagged to the reading.
    let covered: Int
    let total: Int
    /// LOS with in-app questions that have never been tried.
    let untouchedLOS: Int
    let items: [LOSItemCoverage]

    var id: String { readingID }
    var isLowSample: Bool { mcAttempted < ProgressOverview.readingLowSample }
}

struct BookProgressRow: Identifiable, Equatable {
    let areaID: String
    let name: String
    /// Midpoint exam weight, in percent.
    let weight: Double
    let rate: Double?
    let mcAttempted: Int
    /// Distinct in-app questions answered in the book, and the book's total.
    let covered: Int
    let total: Int
    let readings: [ReadingProgressRow]

    var id: String { areaID }
    var isLowSample: Bool { mcAttempted < ReadinessStats.lowSampleThreshold }
    var coverage: Double { total > 0 ? Double(covered) / Double(total) : 0 }
}

/// One line of the "Study next" card.
struct StudyNextRow: Identifiable, Equatable {
    enum Reason: Equatable {
        /// Lowest accuracy among readings with enough questions.
        case weak(rate: Double, attempted: Int)
        /// Has in-app questions, none of them answered yet.
        case notStarted(questions: Int)
    }

    let readingID: String
    let areaID: String?
    let reason: Reason
    let untouchedLOS: Int

    var id: String { readingID }
}

enum ProgressOverview {
    /// Below this, a reading's percentage is flagged. Lower than the book
    /// threshold because a reading has far fewer questions.
    static let readingLowSample = 10

    /// The plan finishes the app's unseen questions by the end of January,
    /// leaving February for mocks and review.
    static let bankDeadline: Date = {
        Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 31))!
    }()

    // MARK: Pace

    /// When each question was first answered. Takes pairs, not `Attempt`, so
    /// it tests without SwiftData.
    static func firstSeen(_ answers: [(questionID: String, date: Date)]) -> [String: Date] {
        var first: [String: Date] = [:]
        for answer in answers {
            if let seen = first[answer.questionID], seen <= answer.date { continue }
            first[answer.questionID] = answer.date
        }
        return first
    }

    static func bankPace(
        firstSeen: [String: Date],
        totalQuestions: Int,
        deadline: Date = bankDeadline,
        windowDays: Int = 7,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> BankPace {
        let today = calendar.startOfDay(for: now)
        // The window ends now and covers the previous `windowDays` days,
        // today included, so a half-finished today does not drag the average
        // down by more than a fraction of a day.
        let windowStart = calendar.date(byAdding: .day, value: -(windowDays - 1), to: today) ?? today
        let recent = firstSeen.values.filter { $0 >= windowStart && $0 <= now }.count
        let end = calendar.startOfDay(for: deadline)
        let daysLeft = max(0, (calendar.dateComponents([.day], from: today, to: end).day ?? 0) + 1)
        return BankPace(
            recentPerDay: windowDays > 0 ? Double(recent) / Double(windowDays) : 0,
            windowDays: windowDays,
            unseen: max(0, totalQuestions - firstSeen.count),
            deadline: deadline,
            daysLeft: daysLeft
        )
    }

    // MARK: Milestones

    /// The first event on or after today, from (date, label) pairs in any
    /// order. Mock labels on the plan read "MOCK: Deep 3 Practice Exam 1";
    /// the prefix is dropped.
    static func nextMilestone(
        _ events: [(date: Date, label: String)],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> Milestone? {
        let today = calendar.startOfDay(for: now)
        guard let next = events
            .filter({ calendar.startOfDay(for: $0.date) >= today })
            .min(by: { $0.date < $1.date })
        else { return nil }
        return Milestone(
            label: cleanMockLabel(next.label),
            date: next.date,
            daysAway: calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: next.date)).day ?? 0
        )
    }

    static func cleanMockLabel(_ label: String) -> String {
        var text = label
        for prefix in ["MOCK:", "Mock:", "MOCK -", "MOCK"] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Books

    /// One row per book, in exam-weight order, joining three things the old
    /// screen showed in three places: pooled accuracy (`Readiness`), in-app
    /// coverage (`TopicProgress`) and per-LOS coverage (`LOSAreaCoverage`).
    static func bookRows(
        readiness: Readiness,
        scores: [ReadingScore],
        coverage: [LOSAreaCoverage],
        bookCoverage: [String: (covered: Int, total: Int)],
        readingName: (LOSReadingCoverage) -> String
    ) -> [BookProgressRow] {
        let scoreByReading = Dictionary(uniqueKeysWithValues: scores.map { ($0.readingID, $0) })
        let coverageByArea = Dictionary(coverage.map { ($0.areaID, $0) }, uniquingKeysWith: { first, _ in first })
        return readiness.areas
            .sorted { lhs, rhs in
                if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
                return lhs.areaID < rhs.areaID
            }
            .map { area in
                let readings = (coverageByArea[area.areaID]?.readings ?? []).map { reading in
                    let score = scoreByReading[reading.readingID]
                    return ReadingProgressRow(
                        readingID: reading.readingID,
                        name: readingName(reading),
                        rate: score?.rate,
                        mcAttempted: score?.mcAttempted ?? 0,
                        sources: score?.sources ?? [],
                        covered: reading.attempted,
                        total: reading.questionCount,
                        untouchedLOS: untouchedLOS(reading),
                        items: reading.items
                    )
                }
                let counts = bookCoverage[area.areaID]
                return BookProgressRow(
                    areaID: area.areaID,
                    name: coverageByArea[area.areaID]?.areaName ?? area.areaID,
                    weight: area.weight,
                    rate: area.rate,
                    mcAttempted: area.mcAttempted,
                    covered: counts?.covered ?? 0,
                    total: counts?.total ?? 0,
                    readings: readings
                )
            }
    }

    static func untouchedLOS(_ reading: LOSReadingCoverage) -> Int {
        reading.items.filter { $0.questionCount > 0 && $0.attempted == 0 }.count
    }

    // MARK: Study next

    /// What to open next: the weakest readings first, then readings never
    /// started, heaviest book first. Weak readings are the bigger lever this
    /// close to the exam, so they lead; untouched readings fill the rest.
    static func studyNext(
        scores: [ReadingScore],
        coverage: [LOSAreaCoverage],
        weights: [String: Double] = ReadinessStats.examWeights,
        weakLimit: Int = 4,
        limit: Int = 6
    ) -> [StudyNextRow] {
        var readingByID: [String: (area: String, reading: LOSReadingCoverage)] = [:]
        for area in coverage {
            for reading in area.readings where readingByID[reading.readingID] == nil {
                readingByID[reading.readingID] = (area.areaID, reading)
            }
        }

        var rows: [StudyNextRow] = []
        for score in ReadinessStats.weakest(scores, limit: weakLimit) {
            guard let rate = score.rate, rate < ReadinessStats.target else { continue }
            let match = readingByID[score.readingID]
            rows.append(StudyNextRow(
                readingID: score.readingID,
                areaID: match?.area,
                reason: .weak(rate: rate, attempted: score.mcAttempted),
                untouchedLOS: match.map { untouchedLOS($0.reading) } ?? 0
            ))
        }

        let scored = Set(scores.filter { $0.mcAttempted > 0 }.map(\.readingID))
        let listed = Set(rows.map(\.readingID))
        var candidates: [(area: String, reading: LOSReadingCoverage)] = []
        for area in coverage {
            for reading in area.readings
            where reading.questionCount > 0 && reading.attempted == 0
                && !scored.contains(reading.readingID) && !listed.contains(reading.readingID) {
                candidates.append((area: area.areaID, reading: reading))
            }
        }
        let notStarted = candidates
            .sorted { lhs, rhs in
                let l = weights[lhs.area] ?? 0, r = weights[rhs.area] ?? 0
                if l != r { return l > r }
                return lhs.reading.readingID < rhs.reading.readingID
            }
        for item in notStarted where rows.count < limit {
            rows.append(StudyNextRow(
                readingID: item.reading.readingID,
                areaID: item.area,
                reason: .notStarted(questions: item.reading.questionCount),
                untouchedLOS: untouchedLOS(item.reading)
            ))
        }
        return Array(rows.prefix(limit))
    }

    /// Readings with questions that have not been started, for the summary
    /// line under the list.
    static func notStartedCount(scores: [ReadingScore], coverage: [LOSAreaCoverage]) -> Int {
        let scored = Set(scores.filter { $0.mcAttempted > 0 }.map(\.readingID))
        return coverage.flatMap(\.readings)
            .filter { $0.questionCount > 0 && $0.attempted == 0 && !scored.contains($0.readingID) }
            .count
    }
}
