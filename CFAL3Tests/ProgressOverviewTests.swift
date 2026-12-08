import XCTest
@testable import CFAL3

final class ProgressOverviewTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func item(_ id: String, attempted: Int, total: Int, rate: Double? = nil) -> LOSItemCoverage {
        LOSItemCoverage(
            losID: id, letter: String(id.suffix(1)), displayText: id,
            attempted: attempted, questionCount: total, correctRate: rate
        )
    }

    private func reading(_ id: String, attempted: Int, total: Int, items: [LOSItemCoverage] = []) -> LOSReadingCoverage {
        LOSReadingCoverage(
            readingID: id, readingName: id.uppercased(), attempted: attempted,
            questionCount: total, caseQuestionCount: 0, drillQuestionCount: total,
            correctRate: nil, items: items
        )
    }

    private func score(_ id: String, attempted: Int, correct: Int, sources: [QuestionSource] = [.app]) -> ReadingScore {
        ReadingScore(
            readingID: id, mcAttempted: attempted, mcCorrect: correct,
            pointsEarned: 0, pointsPossible: 0, sources: sources
        )
    }

    // MARK: Pace

    func testFirstSeenKeepsTheEarliestAnswer() {
        let first = ProgressOverview.firstSeen([
            (questionID: "q1", date: date(2026, 12, 5)),
            (questionID: "q1", date: date(2026, 12, 1)),
            (questionID: "q2", date: date(2026, 12, 7)),
        ])
        XCTAssertEqual(first["q1"], date(2026, 12, 1))
        XCTAssertEqual(first.count, 2)
    }

    func testPaceCountsOnlyQuestionsFirstSeenInTheWindow() {
        let now = date(2026, 12, 8, hour: 18)
        var first: [String: Date] = [:]
        // 14 new in the last 7 days (Dec 2...8), 10 older ones that do not count.
        for i in 0..<14 { first["new\(i)"] = date(2026, 12, 2 + i % 7) }
        for i in 0..<10 { first["old\(i)"] = date(2026, 11, 20) }
        let pace = ProgressOverview.bankPace(
            firstSeen: first, totalQuestions: 124,
            deadline: date(2026, 12, 17), now: now, calendar: calendar
        )
        XCTAssertEqual(pace.recentPerDay, 2, accuracy: 0.001)
        XCTAssertEqual(pace.unseen, 100)
        // Dec 8 through Dec 17, both included.
        XCTAssertEqual(pace.daysLeft, 10)
        XCTAssertEqual(pace.neededPerDay ?? 0, 10, accuracy: 0.001)
        XCTAssertFalse(pace.isOnTrack)
    }

    func testPaceIsOnTrackWhenRecentKeepsUp() {
        let now = date(2026, 12, 8)
        var first: [String: Date] = [:]
        for i in 0..<70 { first["q\(i)"] = date(2026, 12, 2 + i % 7) }
        let pace = ProgressOverview.bankPace(
            firstSeen: first, totalQuestions: 170,
            deadline: date(2026, 12, 17), now: now, calendar: calendar
        )
        XCTAssertTrue(pace.isOnTrack, "10/day recent against 10/day needed")
    }

    func testPaceAfterDeadlineHasNoNeededRate() {
        let pace = ProgressOverview.bankPace(
            firstSeen: [:], totalQuestions: 50,
            deadline: date(2026, 12, 1), now: date(2026, 12, 8), calendar: calendar
        )
        XCTAssertEqual(pace.daysLeft, 0)
        XCTAssertNil(pace.neededPerDay)
        XCTAssertFalse(pace.isOnTrack)
    }

    func testFinishedBankIsOnTrack() {
        let pace = ProgressOverview.bankPace(
            firstSeen: ["q1": date(2026, 11, 1)], totalQuestions: 1,
            deadline: date(2027, 1, 31), now: date(2026, 12, 8), calendar: calendar
        )
        XCTAssertEqual(pace.unseen, 0)
        XCTAssertTrue(pace.isOnTrack)
    }

    // MARK: Milestones

    func testNextMilestoneSkipsPastEventsAndCleansTheLabel() {
        let next = ProgressOverview.nextMilestone(
            [
                (date: date(2027, 1, 2), label: "MOCK: Mark Meldrum Practice Exam 1"),
                (date: date(2026, 12, 1), label: "MOCK: Old one"),
                (date: date(2026, 12, 28), label: "MOCK: Deep 3 Practice Exam 1"),
            ],
            now: date(2026, 12, 8),
            calendar: calendar
        )
        XCTAssertEqual(next?.label, "Deep 3 Practice Exam 1")
        XCTAssertEqual(next?.daysAway, 20)
    }

    func testNextMilestoneTodayIsZeroDays() {
        let next = ProgressOverview.nextMilestone(
            [(date: date(2026, 12, 8, hour: 0), label: "MOCK: Today")],
            now: date(2026, 12, 8, hour: 20),
            calendar: calendar
        )
        XCTAssertEqual(next?.daysAway, 0)
    }

    // MARK: Books

    func testBookRowsJoinAccuracyCoverageAndReadingsInWeightOrder() {
        let scores = [
            score("pe1", attempted: 20, correct: 10, sources: [.app, .mm]),
            score("eth1", attempted: 40, correct: 34),
        ]
        let readiness = ReadinessStats.readiness(
            scores,
            areaForReading: ["pe1": "performance_measurement", "eth1": "ethical_and_professional_standards"]
        )
        let coverage = [
            LOSAreaCoverage(areaID: "performance_measurement", areaName: "Performance", readings: [
                reading("pe1", attempted: 12, total: 40, items: [
                    item("pe1a", attempted: 5, total: 10, rate: 0.6),
                    item("pe1b", attempted: 0, total: 8),
                    item("pe1c", attempted: 0, total: 0),
                ]),
            ]),
        ]
        let rows = ProgressOverview.bookRows(
            readiness: readiness,
            scores: scores,
            coverage: coverage,
            bookCoverage: ["performance_measurement": (covered: 12, total: 40)],
            readingName: { $0.readingName }
        )
        XCTAssertEqual(rows.first?.areaID, "portfolio_management_pathway", "heaviest book first")
        let pe = rows.first { $0.areaID == "performance_measurement" }
        XCTAssertEqual(pe?.rate ?? 0, 0.5, accuracy: 0.001)
        XCTAssertEqual(pe?.covered, 12)
        XCTAssertEqual(pe?.total, 40)
        XCTAssertEqual(pe?.readings.count, 1)
        XCTAssertEqual(pe?.readings.first?.name, "PE1")
        XCTAssertEqual(pe?.readings.first?.sources, [.app, .mm])
        XCTAssertEqual(pe?.readings.first?.untouchedLOS, 1, "an LOS with no app questions is not untouched")
        let ethics = rows.first { $0.areaID == "ethical_and_professional_standards" }
        XCTAssertEqual(ethics?.readings.count, 0)
        XCTAssertEqual(ethics?.total, 0)
    }

    // MARK: Study next

    func testStudyNextLeadsWithWeakReadingsThenNotStartedByWeight() {
        let scores = [
            score("weak", attempted: 20, correct: 9),
            score("fine", attempted: 20, correct: 18),
            score("tiny", attempted: 4, correct: 0),
        ]
        let coverage = [
            LOSAreaCoverage(areaID: "performance_measurement", areaName: "PM", readings: [
                reading("weak", attempted: 20, total: 30),
                reading("pmNew", attempted: 0, total: 25),
            ]),
            LOSAreaCoverage(areaID: "portfolio_management_pathway", areaName: "Pathway", readings: [
                reading("pathNew", attempted: 0, total: 30),
                reading("noQs", attempted: 0, total: 0),
            ]),
        ]
        let rows = ProgressOverview.studyNext(scores: scores, coverage: coverage)
        XCTAssertEqual(rows.map(\.readingID), ["weak", "pathNew", "pmNew"])
        XCTAssertEqual(rows.first?.areaID, "performance_measurement")
        if case .weak(let rate, let n) = rows.first?.reason {
            XCTAssertEqual(rate, 0.45, accuracy: 0.001)
            XCTAssertEqual(n, 20)
        } else {
            XCTFail("first row should be a weak reading")
        }
        XCTAssertEqual(ProgressOverview.notStartedCount(scores: scores, coverage: coverage), 2)
    }

    func testStudyNextLeavesOutReadingsScoredElsewhere() {
        // Recorded Meldrum sitting, no app questions tried: started, not new.
        let scores = [score("mmOnly", attempted: 15, correct: 12, sources: [.mm])]
        let coverage = [
            LOSAreaCoverage(areaID: "asset_allocation", areaName: "AA", readings: [
                reading("mmOnly", attempted: 0, total: 20),
            ]),
        ]
        XCTAssertTrue(ProgressOverview.studyNext(scores: scores, coverage: coverage).isEmpty)
        XCTAssertEqual(ProgressOverview.notStartedCount(scores: scores, coverage: coverage), 0)
    }

    func testStudyNextRespectsTheLimit() {
        let readings = (0..<10).map { reading("r\($0)", attempted: 0, total: 5) }
        let coverage = [LOSAreaCoverage(areaID: "asset_allocation", areaName: "AA", readings: readings)]
        XCTAssertEqual(ProgressOverview.studyNext(scores: [], coverage: coverage, limit: 6).count, 6)
    }

    // MARK: Drill session

    func testDrillSessionPutsUnseenFirst() {
        let ids = (0..<30).map { "q\($0)" }
        let seen = Set((0..<25).map { "q\($0)" })
        let session = ProgressDrill.session(ids, attempted: seen, size: 10)
        XCTAssertEqual(session.count, 10)
        XCTAssertEqual(Set(session.prefix(5)), Set((25..<30).map { "q\($0)" }))
    }
}
