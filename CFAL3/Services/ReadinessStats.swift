import Foundation

/// The Progress tab's exam-facing numbers, pooled across every question bank.
///
/// Everything here takes plain values, never `Attempt` or
/// `ScheduleBlockResult`, so it can be tested without a model container. The
/// adapters that turn those rows into samples live in `ReadinessSamples`.
///
/// Why pool at all: until now the dashboard only counted questions answered in
/// this app, while most of the work on the weakest readings happens in
/// Meldrum's app, the CFAI bank and the end-of-chapter problems. Those only
/// exist here as scores typed in against a plan block, so the dashboard showed
/// the readings he is worst at as untouched.

/// Where a scored question came from.
enum QuestionSource: String, CaseIterable, Identifiable {
    case app, mm, cfai, eoc

    var id: String { rawValue }

    var label: String {
        switch self {
        case .app: return "CFA App"
        case .mm: return "Mark Meldrum"
        case .cfai: return "CFAI Learning Ecosystem"
        case .eoc: return "CFA EOC"
        }
    }

    /// Questions the bank holds, where that is known and fixed. The app's own
    /// count comes from the loaded content instead, and Meldrum's bank size is
    /// not recorded anywhere in the app.
    var knownTotal: Int? {
        switch self {
        case .cfai: return 1_126
        case .eoc: return 626
        case .app, .mm: return nil
        }
    }
}

/// One scored record: a single in-app answer, or one recorded sitting.
struct ScoredSample: Equatable {
    let source: QuestionSource
    /// Nil for sittings that rank against no single reading (mocks, reviews).
    let readingID: String?
    let date: Date
    let mcAttempted: Int
    let mcCorrect: Int
    let pointsEarned: Int
    let pointsPossible: Int
}

struct ReadingScore: Identifiable, Equatable {
    let readingID: String
    let mcAttempted: Int
    let mcCorrect: Int
    let pointsEarned: Int
    let pointsPossible: Int
    let sources: [QuestionSource]

    var id: String { readingID }

    var rate: Double? {
        mcAttempted > 0 ? Double(mcCorrect) / Double(mcAttempted) : nil
    }

    var essayRate: Double? {
        pointsPossible > 0 ? Double(pointsEarned) / Double(pointsPossible) : nil
    }
}

struct AreaReadiness: Identifiable, Equatable {
    let areaID: String
    /// Midpoint of the exam's published range, in percent.
    let weight: Double
    let mcAttempted: Int
    let mcCorrect: Int

    var id: String { areaID }

    var rate: Double? {
        mcAttempted > 0 ? Double(mcCorrect) / Double(mcAttempted) : nil
    }

    var isLowSample: Bool { mcAttempted < ReadinessStats.lowSampleThreshold }
}

struct Readiness: Equatable {
    let areas: [AreaReadiness]
    /// Exam-weighted accuracy over the books that have any score. Nil when
    /// none does.
    let weightedRate: Double?
    /// Share of the exam's weight that `weightedRate` is built on, 0...1. A
    /// score over two books is not a score over the exam, and says so.
    let measuredWeight: Double
}

struct WeeklyAccuracy: Identifiable, Equatable {
    let weekStart: Date
    let attempted: Int
    let correct: Int

    var id: Date { weekStart }

    var rate: Double? {
        attempted > 0 ? Double(correct) / Double(attempted) : nil
    }
}

struct SourceVolume: Identifiable, Equatable {
    let source: QuestionSource
    let done: Int
    let available: Int?

    var id: String { source.rawValue }
}

enum ReadinessStats {
    /// The accuracy the dashboard measures against. CFA Institute does not
    /// publish a pass mark; 70% on practice questions is the usual rule of
    /// thumb, and the screen labels it as a target, not as the pass mark.
    static let target = 0.70

    /// Below this many MC questions a book or reading is flagged, because a
    /// percentage over a dozen questions moves ten points on one answer.
    static let lowSampleThreshold = 30

    /// Midpoints of the 2027 Level III topic weights (Portfolio Management
    /// pathway). Keys are `los_master` area ids.
    static let examWeights: [String: Double] = [
        "asset_allocation": 17.5,
        "portfolio_construction": 17.5,
        "performance_measurement": 7.5,
        "derivatives_and_risk_management": 12.5,
        "ethical_and_professional_standards": 12.5,
        "portfolio_management_pathway": 32.5,
    ]

    // MARK: - Per reading

    static func readingScores(_ samples: [ScoredSample]) -> [ReadingScore] {
        var acc: [String: (a: Int, c: Int, e: Int, p: Int, s: Set<QuestionSource>)] = [:]
        for sample in samples {
            guard let id = sample.readingID else { continue }
            var row = acc[id] ?? (0, 0, 0, 0, [])
            row.a += sample.mcAttempted
            row.c += sample.mcCorrect
            row.e += sample.pointsEarned
            row.p += sample.pointsPossible
            row.s.insert(sample.source)
            acc[id] = row
        }
        let order = QuestionSource.allCases
        return acc.map { id, row in
            ReadingScore(
                readingID: id,
                mcAttempted: row.a,
                mcCorrect: row.c,
                pointsEarned: row.e,
                pointsPossible: row.p,
                sources: order.filter { row.s.contains($0) }
            )
        }
        .sorted { $0.readingID < $1.readingID }
    }

    /// Lowest MC accuracy first, among readings with at least `minimum`
    /// questions. Ties go to the larger sample, then the id, so the order is
    /// stable between renders.
    static func weakest(
        _ scores: [ReadingScore],
        minimum: Int = 10,
        limit: Int = 6
    ) -> [ReadingScore] {
        scores
            .filter { $0.mcAttempted >= minimum && $0.rate != nil }
            .sorted { lhs, rhs in
                let l = lhs.rate ?? 0, r = rhs.rate ?? 0
                if l != r { return l < r }
                if lhs.mcAttempted != rhs.mcAttempted { return lhs.mcAttempted > rhs.mcAttempted }
                return lhs.readingID < rhs.readingID
            }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - Readiness

    /// Exam-weighted accuracy. Each book's accuracy is pooled over its
    /// readings' questions; books are then weighted by exam weight, using only
    /// books that have a score, and `measuredWeight` reports how much of the
    /// exam that covers.
    static func readiness(
        _ scores: [ReadingScore],
        areaForReading: [String: String],
        weights: [String: Double] = examWeights
    ) -> Readiness {
        var byArea: [String: (a: Int, c: Int)] = [:]
        for score in scores {
            guard let area = areaForReading[score.readingID] else { continue }
            var row = byArea[area] ?? (0, 0)
            row.a += score.mcAttempted
            row.c += score.mcCorrect
            byArea[area] = row
        }
        let areas = weights.keys.sorted().map { id in
            AreaReadiness(
                areaID: id,
                weight: weights[id] ?? 0,
                mcAttempted: byArea[id]?.a ?? 0,
                mcCorrect: byArea[id]?.c ?? 0
            )
        }
        let totalWeight = weights.values.reduce(0, +)
        let measured = areas.filter { $0.rate != nil }
        let measuredWeight = measured.map(\.weight).reduce(0, +)
        let weighted: Double? = measuredWeight > 0
            ? measured.map { ($0.rate ?? 0) * $0.weight }.reduce(0, +) / measuredWeight
            : nil
        return Readiness(
            areas: areas,
            weightedRate: weighted,
            measuredWeight: totalWeight > 0 ? measuredWeight / totalWeight : 0
        )
    }

    // MARK: - Trend

    /// MC accuracy per calendar week, oldest first, ending with the current
    /// week. Takes EVERY attempt, not the latest per question: the trend is
    /// about how each week went, so a retry is a fresh data point here.
    static func weeklyAccuracy(
        _ samples: [ScoredSample],
        weeks: Int = 8,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [WeeklyAccuracy] {
        guard weeks > 0,
              let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start
        else { return [] }
        let starts = (0..<weeks).reversed().compactMap {
            calendar.date(byAdding: .weekOfYear, value: -$0, to: thisWeek)
        }
        guard let first = starts.first else { return [] }
        var acc: [Date: (a: Int, c: Int)] = [:]
        for sample in samples where sample.mcAttempted > 0 && sample.date >= first {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: sample.date)?.start,
                  start <= thisWeek
            else { continue }
            var row = acc[start] ?? (0, 0)
            row.a += sample.mcAttempted
            row.c += sample.mcCorrect
            acc[start] = row
        }
        return starts.map {
            WeeklyAccuracy(weekStart: $0, attempted: acc[$0]?.a ?? 0, correct: acc[$0]?.c ?? 0)
        }
    }

    /// Change from the earlier half of the trend to the later half, in
    /// percentage points. Nil unless both halves have a score.
    static func trendDelta(_ weeks: [WeeklyAccuracy]) -> Double? {
        guard weeks.count >= 2 else { return nil }
        let mid = weeks.count / 2
        func pooled(_ slice: ArraySlice<WeeklyAccuracy>) -> Double? {
            let a = slice.map(\.attempted).reduce(0, +)
            let c = slice.map(\.correct).reduce(0, +)
            return a > 0 ? Double(c) / Double(a) : nil
        }
        guard let early = pooled(weeks[..<mid]), let late = pooled(weeks[mid...]) else { return nil }
        return (late - early) * 100
    }

    // MARK: - Source mix

    /// Questions done per source. For the app this is distinct questions; for
    /// the other banks it is the sum of recorded sittings, which is the only
    /// count there is.
    static func sourceMix(
        _ samples: [ScoredSample],
        appAvailable: Int
    ) -> [SourceVolume] {
        var done: [QuestionSource: Int] = [:]
        for sample in samples {
            done[sample.source, default: 0] += sample.mcAttempted + (sample.pointsPossible > 0 ? 1 : 0)
        }
        return QuestionSource.allCases.map { source in
            SourceVolume(
                source: source,
                done: done[source] ?? 0,
                available: source == .app ? appAvailable : source.knownTotal
            )
        }
    }

    // MARK: - Essays

    static func essayRate(_ samples: [ScoredSample]) -> (earned: Int, possible: Int, rate: Double?) {
        let earned = samples.map(\.pointsEarned).reduce(0, +)
        let possible = samples.map(\.pointsPossible).reduce(0, +)
        return (earned, possible, possible > 0 ? Double(earned) / Double(possible) : nil)
    }

    // MARK: - Recorded sittings

    /// Which bank a recorded sitting came from. App sittings return nil: they
    /// also wrote `Attempt` rows, and counting both would double count them.
    ///
    /// Blocks before November 2026 carry no source, only a title starting
    /// "MM Q:" or "CFAI Q:", so the title is the fallback.
    static func externalSource(raw: String?, label: String) -> QuestionSource? {
        if let raw, let source = QuestionSource(rawValue: raw) {
            return source == .app ? nil : source
        }
        if raw != nil { return nil } // "other" or a value this build does not know
        let upper = label.uppercased()
        if upper.hasPrefix("MM") || upper.hasPrefix("MARK MELDRUM") { return .mm }
        if upper.hasPrefix("CFAI") { return .cfai }
        if upper.hasPrefix("EOC") || upper.hasPrefix("CFA EOC") { return .eoc }
        return nil
    }

    static func date(fromKey key: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: key)
    }
}
