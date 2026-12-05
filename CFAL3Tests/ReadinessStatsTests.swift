import XCTest
@testable import CFAL3

final class ReadinessStatsTests: XCTestCase {

    private let day = Date(timeIntervalSince1970: 1_796_000_000) // Dec 2026

    private func sample(
        _ source: QuestionSource = .app,
        _ reading: String? = "r1",
        attempted: Int = 1,
        correct: Int = 1,
        earned: Int = 0,
        possible: Int = 0,
        date: Date? = nil
    ) -> ScoredSample {
        ScoredSample(
            source: source, readingID: reading, date: date ?? day,
            mcAttempted: attempted, mcCorrect: correct,
            pointsEarned: earned, pointsPossible: possible
        )
    }

    func testReadingScoresPoolEverySource() {
        let scores = ReadinessStats.readingScores([
            sample(.app, "r1", attempted: 1, correct: 1),
            sample(.mm, "r1", attempted: 20, correct: 9),
            sample(.cfai, "r2", attempted: 10, correct: 8),
            sample(.mm, nil, attempted: 50, correct: 40),
        ])
        XCTAssertEqual(scores.count, 2, "a sitting with no reading ranks against none")
        let r1 = scores.first { $0.readingID == "r1" }
        XCTAssertEqual(r1?.mcAttempted, 21)
        XCTAssertEqual(r1?.mcCorrect, 10)
        XCTAssertEqual(r1?.sources, [.app, .mm])
    }

    func testWeakestSkipsSmallSamplesAndSortsLowestFirst() {
        let scores = [
            ReadingScore(readingID: "a", mcAttempted: 40, mcCorrect: 22, pointsEarned: 0, pointsPossible: 0, sources: [.mm]),
            ReadingScore(readingID: "b", mcAttempted: 5, mcCorrect: 0, pointsEarned: 0, pointsPossible: 0, sources: [.app]),
            ReadingScore(readingID: "c", mcAttempted: 30, mcCorrect: 14, pointsEarned: 0, pointsPossible: 0, sources: [.app]),
        ]
        let weakest = ReadinessStats.weakest(scores, minimum: 10, limit: 6)
        XCTAssertEqual(weakest.map(\.readingID), ["c", "a"], "5 questions is too few to rank")
    }

    func testReadinessWeightsByExamWeightOverMeasuredBooksOnly() {
        let weights = ["big": 30.0, "small": 10.0, "empty": 60.0]
        let scores = [
            ReadingScore(readingID: "r1", mcAttempted: 10, mcCorrect: 8, pointsEarned: 0, pointsPossible: 0, sources: [.app]),
            ReadingScore(readingID: "r2", mcAttempted: 10, mcCorrect: 4, pointsEarned: 0, pointsPossible: 0, sources: [.mm]),
        ]
        let readiness = ReadinessStats.readiness(
            scores, areaForReading: ["r1": "big", "r2": "small"], weights: weights
        )
        // (0.8 * 30 + 0.4 * 10) / 40 = 0.7
        XCTAssertEqual(readiness.weightedRate ?? 0, 0.7, accuracy: 1e-9)
        XCTAssertEqual(readiness.measuredWeight, 0.4, accuracy: 1e-9)
        XCTAssertNil(readiness.areas.first { $0.areaID == "empty" }?.rate)
    }

    func testReadinessIsNilWithNoScores() {
        let readiness = ReadinessStats.readiness([], areaForReading: [:])
        XCTAssertNil(readiness.weightedRate)
        XCTAssertEqual(readiness.measuredWeight, 0)
        XCTAssertEqual(readiness.areas.count, ReadinessStats.examWeights.count)
    }

    func testExamWeightsSumToOneHundred() {
        XCTAssertEqual(ReadinessStats.examWeights.values.reduce(0, +), 100, accuracy: 1e-9)
    }

    func testWeeklyAccuracyBucketsByWeekAndIgnoresOldOrFutureSamples() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = day
        let lastWeek = calendar.date(byAdding: .day, value: -7, to: now)!
        let longAgo = calendar.date(byAdding: .day, value: -120, to: now)!
        let future = calendar.date(byAdding: .day, value: 14, to: now)!
        let weeks = ReadinessStats.weeklyAccuracy([
            sample(attempted: 10, correct: 5, date: now),
            sample(.mm, attempted: 10, correct: 9, date: now),
            sample(attempted: 4, correct: 1, date: lastWeek),
            sample(attempted: 100, correct: 0, date: longAgo),
            sample(attempted: 100, correct: 0, date: future),
            sample(attempted: 0, correct: 0, earned: 3, possible: 5, date: now),
        ], weeks: 8, now: now, calendar: calendar)
        XCTAssertEqual(weeks.count, 8)
        XCTAssertEqual(weeks.last?.attempted, 20)
        XCTAssertEqual(weeks.last?.correct, 14)
        XCTAssertEqual(weeks[6].attempted, 4)
        XCTAssertEqual(weeks.dropLast(2).map(\.attempted).reduce(0, +), 0)
    }

    func testTrendDeltaComparesHalves() {
        let start = day
        let weeks = (0..<4).map { i in
            WeeklyAccuracy(weekStart: start.addingTimeInterval(Double(i) * 604_800),
                           attempted: 10, correct: i < 2 ? 5 : 7)
        }
        XCTAssertEqual(ReadinessStats.trendDelta(weeks) ?? 0, 20, accuracy: 1e-9)
        let empty = weeks.map { WeeklyAccuracy(weekStart: $0.weekStart, attempted: 0, correct: 0) }
        XCTAssertNil(ReadinessStats.trendDelta(empty))
    }

    func testSourceMixCountsEssaysAsOneQuestion() {
        let mix = ReadinessStats.sourceMix([
            sample(.app, attempted: 1, correct: 1),
            sample(.app, attempted: 0, correct: 0, earned: 2, possible: 3),
            sample(.cfai, attempted: 40, correct: 30),
        ], appAvailable: 5_000)
        XCTAssertEqual(mix.first { $0.source == .app }?.done, 2)
        XCTAssertEqual(mix.first { $0.source == .app }?.available, 5_000)
        XCTAssertEqual(mix.first { $0.source == .cfai }?.done, 40)
        XCTAssertEqual(mix.first { $0.source == .cfai }?.available, 1_126)
        XCTAssertNil(mix.first { $0.source == .mm }?.available)
    }

    /// App sittings also wrote attempts, so counting the recorded row too
    /// would double count them.
    func testExternalSourceSkipsAppSittings() {
        XCTAssertNil(ReadinessStats.externalSource(raw: "app", label: "CFA App - Book 1 - CME pt 1"))
        XCTAssertNil(ReadinessStats.externalSource(raw: "other", label: "MM Q: CME"))
        XCTAssertEqual(ReadinessStats.externalSource(raw: "mm", label: "x"), .mm)
        XCTAssertEqual(ReadinessStats.externalSource(raw: "eoc", label: "x"), .eoc)
    }

    func testExternalSourceFallsBackToTheTitleForOldBlocks() {
        XCTAssertEqual(ReadinessStats.externalSource(raw: nil, label: "MM Q: Currency"), .mm)
        XCTAssertEqual(ReadinessStats.externalSource(raw: nil, label: "CFAI Q: Trade"), .cfai)
        XCTAssertNil(ReadinessStats.externalSource(raw: nil, label: "CFA App - Book 2"))
        XCTAssertNil(ReadinessStats.externalSource(raw: nil, label: "Mock exam 1"))
    }

    func testEssayRate() {
        let essay = ReadinessStats.essayRate([
            sample(attempted: 0, correct: 0, earned: 3, possible: 6),
            sample(attempted: 0, correct: 0, earned: 1, possible: 2),
        ])
        XCTAssertEqual(essay.earned, 4)
        XCTAssertEqual(essay.possible, 8)
        XCTAssertEqual(essay.rate ?? 0, 0.5, accuracy: 1e-9)
    }
}
