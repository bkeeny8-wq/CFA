import XCTest
@testable import CFAL3

final class StudyScheduleTests: XCTestCase {
    private var schedule: StudySchedule!

    override func setUp() {
        super.setUp()
        let url = Bundle(identifier: "com.brandonkeeny.CFAL3")?
            .url(forResource: "study_schedule", withExtension: "json")
            ?? Bundle(for: StudyScheduleTests.self)
                .url(forResource: "study_schedule", withExtension: "json")
        let data = try! Data(contentsOf: try XCTUnwrap(url, "study_schedule.json not found"))
        schedule = try! JSONDecoder().decode(StudySchedule.self, from: data)
    }

    /// 580.67. The 316-hour slate rebuilt everything from 6 November, and
    /// 74.7 hours of commute drilling were then added on top of it: 35 minutes
    /// each way on 64 weekdays. Day hours are fractional now because a commute
    /// day is 1h at a desk plus 70 minutes of travel.
    ///
    /// The accuracy is 0.01 rather than 0.001 because 70 minutes is not a
    /// round number of hours and the day totals carry a repeating fraction.
    ///
    /// Both assertions stay. The declared total and the summed days are
    /// independent, and the split is the only thing that catches a day edit
    /// that forgets the header.
    func testSchedulePins() {
        XCTAssertEqual(schedule.version, 1)
        XCTAssertEqual(schedule.days.count, 230)
        // 583.67 since 6 December: Christmas took 27 December's 6 hours and
        // 29-31 December became 9-hour days.
        XCTAssertEqual(schedule.totalPlannedHours, 583.67, accuracy: 0.01)
        let summed = schedule.days.reduce(0.0) { $0 + $1.hours }
        XCTAssertEqual(summed, 583.67, accuracy: 0.01)
        XCTAssertEqual(schedule.examDate, "2027-02-20")
    }

    func testCompletedFirstSevenDays() {
        let firstSeven = Array(schedule.days.prefix(7))
        XCTAssertEqual(firstSeven.map(\.date), [
            "2026-07-06",
            "2026-07-07",
            "2026-07-08",
            "2026-07-09",
            "2026-07-10",
            "2026-07-11",
            "2026-07-12",
        ])
        let expectedHours = firstSeven.reduce(0.0) { $0 + $1.hours }
        XCTAssertEqual(expectedHours, 6.0, accuracy: 0.001)

        let completions = firstSeven.map {
            DayCompletion(dateKey: $0.date, completedHours: $0.hours)
        }
        XCTAssertEqual(ScheduleProgress.completedHours(completions: completions), 6.0, accuracy: 0.001)
    }

    /// The cutoff is planned-through-YESTERDAY: today's hours are not a debt
    /// until today is over, or the plan would report you behind from the
    /// moment you wake up.
    ///
    /// The reference date matters more than it looks. This used to sit on
    /// 2026-07-12, which the bundled schedule gives 0.0 hours — a rest day —
    /// so "through yesterday" and "through today" both summed to 6.0 and the
    /// assertion held whichever cutoff the code used. 2026-07-13 is worth
    /// 1.25h, so the two answers differ and the test can see which one it got.
    func testDeltaUsesPlannedThroughYesterday() throws {
        let reference = try XCTUnwrap(ScheduleDates.parse("2026-07-13"))
        let todaysHours = try XCTUnwrap(schedule.days.first { $0.date == "2026-07-13" }?.hours)

        // The reference day has to carry hours or the two cutoffs give the
        // same answer and this test proves nothing. That is exactly what it
        // used to do: it sat on 2026-07-12, a 0.0-hour rest day, so `delta`
        // could have used either function and still read 0.0.
        XCTAssertEqual(todaysHours, 1.25, accuracy: 0.001)

        let throughYesterday = ScheduleProgress.plannedThroughYesterday(schedule: schedule, now: reference)
        let throughToday = ScheduleProgress.plannedToDate(schedule: schedule, now: reference)
        XCTAssertEqual(throughYesterday, 6.0, accuracy: 0.001)
        XCTAssertEqual(throughToday, 7.25, accuracy: 0.001)
        XCTAssertNotEqual(throughYesterday, throughToday, "the cutoffs must differ here")

        // Six planned, six done: level. Today's 1.25h is not a debt until
        // today is over, or the plan reports you behind the moment you wake up.
        let completions = schedule.days.prefix(6).map {
            DayCompletion(dateKey: $0.date, completedHours: $0.hours)
        }
        let delta = ScheduleProgress.delta(schedule: schedule, completions: completions, now: reference)
        XCTAssertEqual(delta, 0.0, accuracy: 0.001,
                       "delta counted today's hours as already owed")
    }

    func testUnknownBlockKindDecodesAsOther() throws {
        let json = """
        {
          "start": "06:00",
          "label": "Custom block",
          "minutes": 30,
          "kind": "future_kind"
        }
        """.data(using: .utf8)!
        let block = try JSONDecoder().decode(ScheduleBlock.self, from: json)
        XCTAssertEqual(block.kind, .other)
        XCTAssertNil(block.readingID)
        XCTAssertNil(block.questionSource, "an absent source must stay absent, not default to app")
        XCTAssertTrue(block.readingIDs.isEmpty)
    }

    func testQuestionSourceDecodes() throws {
        let json = """
        {
          "start": "09:00",
          "label": "MM Q: B6-M5 Yield Curve Strategies",
          "minutes": 60,
          "kind": "questions",
          "book": 6,
          "reading_id": "yield_curve_strategies",
          "question_source": "mm"
        }
        """.data(using: .utf8)!
        let block = try JSONDecoder().decode(ScheduleBlock.self, from: json)
        XCTAssertEqual(block.questionSource, .mm)
        XCTAssertTrue(block.questionSource?.isMeldrum == true)
    }

    /// The failure this guards is not cosmetic. Without the fallback init, one
    /// bad value throws, ContentLoader's `try?` turns the throw into a nil
    /// schedule, and the Plan tab renders "No study schedule" while nothing is
    /// logged — a whole-tab outage from a typo in one of 300 blocks.
    func testUnknownQuestionSourceDecodesAsOtherAndDoesNotThrow() throws {
        let json = """
        {
          "start": "06:00",
          "label": "Q: somewhere new",
          "minutes": 60,
          "kind": "questions",
          "question_source": "schweser"
        }
        """.data(using: .utf8)!
        let block = try JSONDecoder().decode(ScheduleBlock.self, from: json)
        XCTAssertEqual(block.questionSource, .other)
        XCTAssertNil(BlockSourceBadge.text(for: .other),
                     "an unknown source is a content bug to leave invisible, not a fourth badge")
        // "cfai" used to be the unknown value here, which stopped testing
        // anything the moment CFA Institute's bank became a real case.
        XCTAssertEqual(BlockSourceBadge.text(for: .cfai), "CFAI")
    }

    /// Every reading has to appear somewhere in the run to the exam, or the
    /// plan quietly leaves part of the curriculum unpractised. Counted through
    /// `readingIDs` so a bundled block credits both of its readings.
    func testEveryReadingGetsABlockBeforeTheExam() {
        let plan = schedule.days.filter { $0.date >= "2026-11-06" }
        let covered = Set(plan.flatMap(\.blocks).flatMap(\.readingIDs))
        // 36 until the two institutional case studies left on 8 December 2026.
        XCTAssertEqual(covered.count, 34, "readings with no block: see los_master")
    }

    /// Scoped to the rebuilt window on purpose. The invariant does NOT hold
    /// file-wide: blocks before 6 November predate the distinction and carry
    /// no source at all.
    func testEveryQuestionBlockDeclaresABank() {
        let plan = schedule.days.filter { $0.date >= "2026-11-06" }.flatMap(\.blocks)
        // 389 until 6 December, when 29-31 December became nine-hour days.
        XCTAssertEqual(plan.count, 392, "264 planned blocks plus 128 commute legs")

        for block in plan {
            if block.kind == .questions {
                XCTAssertNotNil(block.questionSource, "unsourced question block: \(block.label)")
                XCTAssertNotEqual(block.questionSource, .other, block.label)
            } else {
                XCTAssertNil(block.questionSource,
                             "\(block.label) is \(block.kind), it has nothing to source")
            }
        }

        // All four banks are in play. A regression that collapsed the plan
        // onto one of them would still satisfy every assertion above.
        let sources = plan.compactMap(\.questionSource)
        // 218 / 74 / 63 until the desk blocks from 5 December were re-slanted
        // into four phases (scripts/reslant_study_schedule.py), then 231 / 64 /
        // 60 until end-of-chapter came in on 4 December and took desk drill
        // and Meldrum time. See testThePlanMovesFromThisAppToTheExternalBanks.
        // 199 until 31 commute drill legs became audio episodes on 4 December
        // (scripts/add_listen_legs.py).
        // 168 / 81 / 35 until 12 December 2026, when Brandon set out to finish
        // every app drill by 18 December: that week's 13 CFA Institute and
        // end-of-chapter desk blocks became drill blocks (5 CFAI, 8 EOC).
        // Then 190 / 40 / 73 / 24 when he pulled every January and February
        // case's multiple choice into nine late-December hours (3 each from
        // Meldrum, CFA Institute and end-of-chapter).
        XCTAssertEqual(sources.filter { $0 == .app }.count, 190)
        // Meldrum 51, CFAI 75, EOC 30 until 6 December: phases 3 and 4 gave
        // 8 Meldrum blocks to CFAI and EOC (4 each), then the three added
        // Christmas-week hours went 2 to CFAI and 1 to EOC.
        XCTAssertEqual(sources.filter { $0 == .mm }.count, 40)
        XCTAssertEqual(sources.filter { $0 == .cfai }.count, 73)
        XCTAssertEqual(sources.filter { $0 == .eoc }.count, 24)

        // Every commute leg is this app's drills, the only bank that works
        // on a phone with no calculator — or the reading's audio episode.
        let commute = plan.filter(\.isCommute)
        XCTAssertEqual(commute.count, 128)
        XCTAssertEqual(commute.filter { $0.minutes == 35 }.count, 128)
        for block in commute {
            XCTAssertNotNil(block.readingID, block.label)
            if block.kind == .listen {
                XCTAssertNil(block.questionSource, block.label)
            } else {
                XCTAssertEqual(block.kind, .questions, block.label)
                XCTAssertEqual(block.questionSource, .app, block.label)
            }
        }
        XCTAssertEqual(commute.filter { $0.kind == .listen }.count, 34)
    }

    /// From 4 December, a commute leg lands on drills or on audio, never on a
    /// reading that has neither to offer a phone.
    ///
    /// The two case-study readings lost their drills that day, on purpose,
    /// and their three commute legs became listening legs. The same day
    /// Brandon's own episodes arrived, and 31 drill legs became listening
    /// legs: two for each of the six weakest readings and one for every other
    /// episode (scripts/add_listen_legs.py). Those carry `audio_episode`.
    /// On 8 December 2026 the case studies left the app, and their three legs
    /// became episodes too: two of Audio 8 (Alternative Investments, where
    /// their LOS are taught) and one of Audio 7 (fixed income).
    func testCommuteLegsOnReadingsWithoutDrillsAreListeningLegs() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        var listening = 0
        for day in schedule.days where day.date >= "2026-12-04" {
            for leg in day.blocks where leg.isCommute {
                let readingID = try XCTUnwrap(leg.readingID, "\(day.date) leg with no reading")
                let hasDrills = content.drillBundle(forReading: readingID) != nil
                if leg.kind == .listen {
                    listening += 1
                } else {
                    XCTAssertTrue(hasDrills,
                                  "\(day.date) \(leg.label): a question leg on a reading with no drills")
                }
            }
        }
        XCTAssertEqual(listening, 34, "31 episode legs plus the 3 former case-study legs")

        // And only commute legs listen: nothing at a desk has become audio.
        let desk = schedule.days.flatMap(\.blocks).filter { !$0.isCommute }
        XCTAssertFalse(desk.contains { $0.kind == .listen })
    }

    func testAListeningLegIsLabelledByItsLegAndDecodes() throws {
        let json = #"{"start":"07:15","label":"Commute out: Example","minutes":35,"kind":"listen","reading_id":"x","commute":true}"#
        let leg = try JSONDecoder().decode(ScheduleBlock.self, from: Data(json.utf8))
        XCTAssertEqual(leg.kind, .listen)
        XCTAssertNil(leg.questionSource)
        XCTAssertEqual(StudyDisplay.scheduleKindLabel(leg), "Commute out",
                       "the leg still wins over the kind on Today")

        let desk = #"{"start":"09:00","label":"Episode","minutes":35,"kind":"listen"}"#
        let block = try JSONDecoder().decode(ScheduleBlock.self, from: Data(desk.utf8))
        XCTAssertEqual(StudyDisplay.scheduleKindLabel(block), "Audio")
    }

    /// Today flags the leg rather than the content type.
    ///
    /// Every commute block sets `kind = .questions`, so a label read off
    /// `kind` alone prints "Drills" against the train and the desk
    /// identically — which is the one distinction the row exists to make.
    /// The direction comes from the label, not the clock: the morning leg
    /// starts 15 minutes after that day's last desk block, so it is 07:15 on
    /// a 1h day and 12:15 on a 2h one.
    func testCommuteLegsAreLabelledByLegNotByKind() {
        let plan = schedule.days.filter { $0.date >= "2026-11-06" }.flatMap(\.blocks)
        let commute = plan.filter(\.isCommute)
        let labelled = commute.map(StudyDisplay.scheduleKindLabel)

        XCTAssertEqual(Set(labelled), ["Commute out", "Commute back"])
        XCTAssertEqual(labelled.filter { $0 == "Commute out" }.count, 64)
        XCTAssertEqual(labelled.filter { $0 == "Commute back" }.count, 64)

        // And nothing at a desk may pick it up. 44 desk blocks also carry
        // `kind = .questions`; if the commute branch leaked into them the
        // assertions above would still pass.
        for block in plan where !block.isCommute {
            XCTAssertFalse(
                StudyDisplay.scheduleKindLabel(block).hasPrefix("Commute"),
                "\(block.label) is not a commute leg"
            )
        }
        XCTAssertEqual(StudyDisplay.scheduleKindLabel(plan[0]), "Notes", plan[0].label)
    }

    /// The rotation contract: one hour, one topic.
    ///
    /// The plan used to spend 2h and 3h at a stretch on a single reading, which
    /// meant a 6h weekend touched three topics. Every question block at the desk
    /// is now exactly an hour, so the same weekend touches six. Mock sittings,
    /// paper reviews, taper hours and the Meldrum video days are deliberately
    /// exempt — a 6h paper is 6h whatever the grid says.
    func testEveryDeskQuestionBlockIsOneHour() {
        let plan = schedule.days.filter { $0.date >= "2026-11-06" }.flatMap(\.blocks)
        let desk = plan.filter { $0.kind == .questions && !$0.isCommute }
        XCTAssertEqual(desk.filter { $0.minutes == 60 }.count, desk.count,
                       "a desk question block is an hour: " +
                       desk.filter { $0.minutes != 60 }.map(\.label).joined(separator: ", "))
        XCTAssertGreaterThan(desk.count, 200)

        // Nothing longer than an hour survives except the four exempt kinds.
        for block in plan where block.minutes > 60 {
            XCTAssertNotEqual(block.kind, .questions, block.label)
        }
    }

    /// No day repeats a topic, and the ride home is a different one.
    ///
    /// The evening leg used to re-run the morning's reading for a third pass.
    /// It now takes a casual topic instead, so a hard morning is not also the
    /// thing being attempted tired on a phone. The morning leg still mirrors
    /// the day's lead block, which is where the consolidation pass went.
    func testADayNeverRepeatsATopicAndTheEveningLegIsADifferentOne() throws {
        for day in schedule.days where day.date >= "2026-11-06" {
            let desk = day.blocks.filter { !$0.isCommute }.compactMap(\.readingID)
            XCTAssertEqual(Set(desk).count, desk.count,
                           "\(day.date) studies the same reading twice at the desk")

            let deskSet = Set(desk)
            for leg in day.blocks where leg.isCommute {
                let id = try XCTUnwrap(leg.readingID, "\(day.date) leg with no reading")
                if leg.label.lowercased().contains("back") {
                    XCTAssertFalse(deskSet.contains(id),
                                   "\(day.date) evening leg re-runs the day's desk work")
                } else if let lead = desk.first {
                    XCTAssertEqual(id, lead,
                                   "\(day.date) morning leg does not mirror the lead block")
                }
            }
        }
    }

    /// A commute day's `hours` counts travel, so Today has to split it.
    ///
    /// 2.17h on screen is not 2.17 hours at a desk, and the desk hour is the
    /// only part of it that is negotiable in the evening.
    func testCommuteDaysSplitDeskHoursFromTravel() {
        let commuteDays = schedule.days.filter(\.hasCommute)
        XCTAssertEqual(commuteDays.count, 64)

        for day in commuteDays {
            XCTAssertEqual(day.commuteMinutes, 70, day.date)
            XCTAssertEqual(
                day.deskHours + Double(day.commuteMinutes) / 60,
                day.hours,
                accuracy: 0.001,
                day.date
            )
            // A day that is all travel and no desk would mean the pairing
            // lost its anchor block, and the leg would have no reading.
            XCTAssertGreaterThanOrEqual(day.deskHours, 1.0, day.date)
        }

        for day in schedule.days where !day.hasCommute {
            XCTAssertEqual(day.commuteMinutes, 0, day.date)
            XCTAssertEqual(day.deskHours, day.hours, accuracy: 0.001, day.date)
        }
    }

    /// No reading is studied mostly on the train.
    ///
    /// The commute carries 128 legs against 230 desk hours, and the evening leg
    /// is drawn from the casual end of the difficulty ranking on purpose — which
    /// points it straight at Ethics, the only genuinely casual material in the
    /// plan and still 12.5% of the exam. Left unbounded that is how a reading
    /// ends up with one desk hour between November and February and everything
    /// else attempted tired on a phone with no calculator. It happened: the nine
    /// guidance readings reached 70% commute, because the generator capped only
    /// the evening leg and the morning leg mirrors the day's lead block for
    /// free. Nothing in the suite noticed, so this is that assertion.
    func testNoReadingIsStudiedMostlyOnTheTrain() throws {
        var total: [String: Int] = [:]
        var travel: [String: Int] = [:]
        var deskBlocks: [String: Int] = [:]

        for day in schedule.days where day.date >= "2026-11-06" {
            for block in day.blocks {
                guard let id = block.readingID else { continue }
                total[id, default: 0] += block.minutes
                if block.isCommute {
                    travel[id, default: 0] += block.minutes
                } else {
                    deskBlocks[id, default: 0] += 1
                }
            }
        }

        XCTAssertEqual(total.count, 34, "every reading should appear in the plan")

        for (id, minutes) in total {
            let share = Double(travel[id] ?? 0) / Double(minutes)
            XCTAssertLessThanOrEqual(
                share, 0.55,
                "\(id) takes \(Int(share * 100))% of its \(minutes)m from commute legs"
            )
            // The share alone would be satisfied by a reading with no desk time
            // and no legs either, so pin the desk work directly.
            XCTAssertGreaterThanOrEqual(
                deskBlocks[id] ?? 0, 1,
                "\(id) is never opened at a desk"
            )
        }
    }

    /// The six papers are the scarcest resource on the plan and the whole
    /// point of the December-January shape. Each is sat on its own day and
    /// reviewed the next, and all of them land before February, which is when
    /// the plan switches to weak topics only.
    func testSixPracticeExamsAreSatAndReviewedBeforeFebruary() throws {
        let mocks = schedule.days
            .filter { $0.date >= "2026-11-06" }
            .flatMap { day in day.blocks.filter { $0.kind == .mock }.map { (day.date, $0) } }
        XCTAssertEqual(mocks.count, 6)
        XCTAssertEqual(Set(mocks.map(\.0)).count, 6, "two papers sat on one day")

        for (date, block) in mocks {
            XCTAssertEqual(block.minutes, 360, "\(date) is not a full sitting")
            XCTAssertLessThan(date, "2027-02-01", "\(date) leaves no time to act on it")

            let next = try XCTUnwrap(
                schedule.days.first { $0.date > date && !$0.isRestDay },
                "nothing follows \(date)"
            )
            XCTAssertTrue(
                next.blocks.contains { $0.kind == .review && $0.label.contains("REVIEW") },
                "\(date) is sat but never reviewed; next study day is \(next.date)"
            )
        }
    }

    /// Christmas, then the week off: 26 and 27 December are rest days,
    /// Practice Exam 1 is sat on the 28th and 29-31 December are full days.
    func testChristmasWeek() throws {
        for date in ["2026-12-26", "2026-12-27"] {
            let day = try XCTUnwrap(schedule.day(forKey: date))
            XCTAssertTrue(day.isRestDay, date)
        }
        let exam = try XCTUnwrap(schedule.day(forKey: "2026-12-28"))
        XCTAssertEqual(exam.blocks.map(\.kind), [.mock])
        for date in ["2026-12-29", "2026-12-30", "2026-12-31"] {
            XCTAssertEqual(schedule.day(forKey: date)?.hours, 9, date)
        }
    }

    /// `ScheduleBlock.id` is start-label, which repeats across days, so
    /// anything persisted has to key on the date too. This pins the property
    /// the storage key depends on.
    func testResultKeyIsUniqueAcrossTheWholePlan() {
        var keys: Set<String> = []
        for day in schedule.days {
            for block in day.blocks {
                XCTAssertTrue(keys.insert(block.resultKey(on: day.date)).inserted,
                              "duplicate result key on \(day.date) at \(block.start)")
            }
        }
        XCTAssertEqual(keys.count, schedule.days.reduce(0) { $0 + $1.blocks.count })

        // And the reason it is needed: the plain block id is NOT unique.
        let ids = schedule.days.flatMap { $0.blocks.map(\.id) }
        XCTAssertLessThan(Set(ids).count, ids.count,
                          "if block ids became unique this key could be simplified")
    }

    /// Labels are data: `ScheduleBlock.id` is built from them and the bundled
    /// Ethics blocks name both modules there. A stored ellipsis would lose the
    /// second one and re-key every saved result the day it was fixed.
    func testNoScheduleLabelIsTruncated() {
        for day in schedule.days {
            for block in day.blocks {
                XCTAssertFalse(block.label.hasSuffix("..."), "\(day.date) \(block.label)")
                XCTAssertFalse(block.label.contains("\u{2026}"), "\(day.date) \(block.label)")
            }
        }
    }

    /// Replaces two tests that counted "B5-M1"-style substrings in block
    /// labels. Every block carrying those codes sat inside the window the
    /// rebuild replaced, so both assertions had quietly become counts of
    /// zero — and substring matching over labels was always the fragile part:
    /// any future "B5-M2x" silently joined the bucket it was meant to exclude.
    ///
    /// What those tests were really protecting is that a plan block opens the
    /// reading it names. That is asserted here directly, against every block
    /// in the file, without depending on how a label happens to be spelled.
    func testEveryBlockReadingIDResolvesToARealReading() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")
        let known = Set((content.losMaster?.areas ?? []).flatMap(\.readings).map(\.id))
        XCTAssertFalse(known.isEmpty)

        var checked = 0
        for day in schedule.days {
            for block in day.blocks {
                for readingID in block.readingIDs {
                    XCTAssertTrue(
                        known.contains(readingID),
                        "\(day.date) \(block.label) points at '\(readingID)'"
                    )
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 100, "the plan barely references any readings")
    }

    /// A block that says "answer in this app" has to have something in this
    /// app to answer. Drills where the reading has them; for the two
    /// case-study readings, which have none by design, the vignette cases
    /// tagged to the reading.
    ///
    /// Mutation: remove a reading's drills without giving the plan anything
    /// else to start, and its blocks become rows with no button.
    func testEveryAppBlockHasSomethingToStart() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        var viaDrills = 0
        var viaNamedCase = 0
        var viaReadingCases = 0
        for day in schedule.days {
            for block in day.blocks where block.questionSource?.isAnsweredInThisApp == true {
                if let caseID = block.caseID {
                    XCTAssertNotNil(content.caseStudy(id: caseID),
                                    "\(day.date) \(block.label): case '\(caseID)' is not in the bank")
                    viaNamedCase += 1
                    continue
                }
                guard let readingID = block.readingID else { continue }
                if content.drillBundle(forReading: readingID) != nil {
                    viaDrills += 1
                } else {
                    XCTAssertFalse(
                        content.caseQuestionIDs(forReading: readingID).isEmpty,
                        "\(day.date) \(block.label): nothing in the app to answer"
                    )
                    viaReadingCases += 1
                }
            }
        }
        XCTAssertGreaterThan(viaDrills, 100)
        XCTAssertEqual(viaNamedCase, 49, "four early sittings in phase 1, then every app block of phases 2 and 3")
        // Was 4 (drill-phase blocks and one commute leg on the two case-study
        // readings, which had no drills) until those readings left the app on
        // 8 December 2026. Every reading left has drills.
        XCTAssertEqual(viaReadingCases, 0)
    }

    /// The shape of the last eleven weeks: the foundation is built in this
    /// app, written answers start a week before the first practice exam, and
    /// the final fortnight belongs to the two external banks, CFA Institute's
    /// largest because its questions are closest to the exam.
    ///
    /// Pinned as shares rather than counts so the intent survives an edit to
    /// a single block. Mutation: restore February to all-app, which is what
    /// the plan did before, and phase 4 fails.
    func testThePlanMovesFromThisAppToTheExternalBanks() {
        func desk(_ first: String, _ last: String) -> [ScheduleBlock] {
            schedule.days
                .filter { $0.date >= first && $0.date <= last }
                .flatMap(\.blocks)
                .filter { $0.kind == .questions && !$0.isCommute }
        }
        func share(_ blocks: [ScheduleBlock], _ source: ScheduleBlockSource) -> Double {
            Double(blocks.filter { $0.questionSource == source }.count) / Double(blocks.count)
        }

        // Phase 1 was all app drills until end-of-chapter came in. The
        // commute legs carry the phone drills; the desk keeps a fifth for the
        // ones that need a calculator, and the rest goes to the books' own
        // problems and CFA Institute's bank, which were short of time.
        //
        // 12 December 2026: 8 / 12 / 20 until Brandon set out to finish every
        // drill in the app by 18 December, and 12-18 December's CFA Institute
        // and end-of-chapter blocks became drill blocks, weakest readings first.
        // 19 December then gave one of each to case multiple choice.
        let foundation = desk("2026-12-05", "2026-12-19")
        XCTAssertEqual(foundation.count, 40)
        XCTAssertEqual(share(foundation, .app), 23.0 / 40, accuracy: 0.02)
        XCTAssertEqual(share(foundation, .cfai), 6.0 / 40, accuracy: 0.02)
        XCTAssertEqual(share(foundation, .eoc), 11.0 / 40, accuracy: 0.02)
        // Phase 1 is drills, except two essay sittings a week from 6 December
        // (added 5 December: 857 drill answers, not one essay).
        let early = schedule.days
            .filter { $0.date >= "2026-12-05" && $0.date <= "2026-12-19" }
            .flatMap { day in day.blocks.filter { $0.caseID != nil }.map { _ in day.date } }
        XCTAssertEqual(early, ["2026-12-06", "2026-12-12", "2026-12-13", "2026-12-17"])

        // 31 / 5 / 12 / 6 until 12 December 2026, when seven of these hours
        // (3 Meldrum, 2 CFA Institute, 2 end-of-chapter) became case
        // multiple choice so every case MC question is answered by 31 December.
        let essayRamp = desk("2026-12-20", "2027-01-10")
        XCTAssertEqual(essayRamp.count, 54)
        XCTAssertEqual(share(essayRamp, .app), 38.0 / 54, accuracy: 0.02)
        XCTAssertEqual(share(essayRamp, .mm), 2.0 / 54, accuracy: 0.02)
        XCTAssertEqual(share(essayRamp, .cfai), 10.0 / 54, accuracy: 0.02)
        XCTAssertEqual(share(essayRamp, .eoc), 4.0 / 54, accuracy: 0.02)

        let examSlant = desk("2027-01-11", "2027-01-31")
        XCTAssertEqual(share(examSlant, .app), 0.30, accuracy: 0.02)
        // 6 December: 2 Meldrum blocks each to CFA Institute and the books
        // here and in phase 4, which were short of time.
        XCTAssertEqual(share(examSlant, .mm), 5.0 / 46, accuracy: 0.02)
        XCTAssertEqual(share(examSlant, .cfai), 20.0 / 46, accuracy: 0.02)
        XCTAssertEqual(share(examSlant, .eoc), 7.0 / 46, accuracy: 0.02)

        let final = desk("2027-02-01", "2027-02-12")
        XCTAssertEqual(share(final, .app), 0.15, accuracy: 0.02)
        XCTAssertEqual(share(final, .mm), 4.0 / 32, accuracy: 0.02)
        XCTAssertEqual(share(final, .cfai), 21.0 / 32, accuracy: 0.02)
        XCTAssertEqual(share(final, .eoc), 2.0 / 32, accuracy: 0.02)

        // In phases 2 and 3, time in this app is an essay sitting, or (late
        // December) the multiple choice of a case sat later.
        for block in essayRamp + examSlant where block.questionSource == .app {
            XCTAssertTrue(block.caseID != nil || !(block.caseMCIDs ?? []).isEmpty,
                          "\(block.label) is an app block with no case to sit")
        }
        // And the first essay sitting comes before the first practice exam.
        let firstCase = schedule.days.first { $0.blocks.contains { $0.caseID != nil } }?.date
        XCTAssertEqual(firstCase, "2026-12-06")
        XCTAssertLessThan(firstCase ?? "9", "2026-12-27")
    }

    /// A case is sat once, on a block about the reading the case is mainly
    /// on, and it has essays in it — otherwise it is not an essay sitting.
    func testEveryCaseSittingIsARealEssayCaseSatOnce() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        var seen: [String: String] = [:]
        for day in schedule.days {
            for block in day.blocks {
                guard let caseID = block.caseID else { continue }
                XCTAssertNil(seen[caseID], "\(caseID) is scheduled on \(seen[caseID] ?? "") and \(day.date)")
                seen[caseID] = day.date

                XCTAssertEqual(block.questionSource, .app, block.label)
                XCTAssertFalse(block.isCommute, "\(day.date): an essay sitting is not phone work")
                XCTAssertEqual(block.minutes, 60)

                let study = try XCTUnwrap(content.caseStudy(id: caseID), caseID)
                XCTAssertTrue(study.questions.contains { $0.type == .essay },
                              "\(caseID) has no essay in it")
                let readingID = try XCTUnwrap(block.readingID, block.label)
                XCTAssertTrue(
                    study.questions.contains { $0.primaryReadingIDs.first == readingID },
                    "\(day.date): \(caseID) is not about \(readingID)"
                )
            }
        }
        XCTAssertEqual(seen.count, 49)
    }

    /// Every study day from 6 December to the end of the final phase opens
    /// with due reviews. On 5 December 464 of 830 review cards were due and 29
    /// of 241 misses had been retried. Mutation: drop the note from one day.
    func testEveryStudyDayStartsWithDueReviews() {
        let days = schedule.days.filter {
            $0.date >= "2026-12-06" && $0.date <= "2027-02-12"
                && $0.blocks.contains { $0.kind == .questions }
        }
        XCTAssertGreaterThan(days.count, 50)
        for day in days {
            // On a day with a commute drill leg the reviews ride the train,
            // so they stop eating CFA Institute and end-of-chapter desk time.
            let onTrain = day.blocks.contains {
                $0.isCommute && $0.kind == .questions && $0.questionSource == .app
            }
            XCTAssertEqual(day.note, onTrain
                           ? "First 20 min of the commute drills: due reviews (Today tab)"
                           : "First 20 min: due reviews (Today tab)", day.date)
        }
    }

    /// Every case in the bank has a slot (6 December: the whole app bank).
    /// The cases no block names ride along on this app's desk blocks, never
    /// twice, and never past the block's hour at 3 minutes a multiple-choice
    /// question and 6 an essay. Mutation: list one case on two blocks.
    func testEveryBankCaseIsScheduledOnceWithinTheHour() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        func minutes(_ id: String) throws -> Int {
            let study = try XCTUnwrap(content.caseStudy(id: id), id)
            return study.questions.reduce(0) { $0 + ($1.type == .essay ? 6 : 3) }
        }
        var seen: [String: String] = [:]
        for day in schedule.days {
            for block in day.blocks {
                let ids = (block.caseID.map { [$0] } ?? []) + (block.alsoCaseIDs ?? [])
                if !(block.alsoCaseIDs ?? []).isEmpty {
                    XCTAssertEqual(block.questionSource, .app, block.label)
                    XCTAssertFalse(block.isCommute, block.label)
                }
                var used = 0
                for id in ids {
                    XCTAssertNil(seen[id], "\(id) on \(seen[id] ?? "") and \(day.date)")
                    seen[id] = day.date
                    used += try minutes(id)
                }
                if !(block.alsoCaseIDs ?? []).isEmpty {
                    XCTAssertLessThanOrEqual(used, block.minutes, "\(day.date) \(block.label)")
                }
            }
        }
        let bank = content.questionBank?.topics.flatMap(\.cases).map(\.id) ?? []
        let missing = bank.filter { seen[$0] == nil }
        XCTAssertEqual(missing, [], "unscheduled cases")
        // 71 until the Karelia and Ridgewood cases left on 8 December 2026.
        XCTAssertEqual(seen.count, 69)
    }

    /// 12 December 2026: every case multiple-choice question is answered by
    /// 31 December. The cases sat in January and February have their MC
    /// pulled into late-December case-MC blocks, each case once, never one
    /// sat by then, and no block past its hour at 3 minutes a question.
    /// Mutation: drop one case from its case-MC block.
    func testEveryCaseMultipleChoiceIsDueByNewYear() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        var pulled: [String: String] = [:]
        var sitting: [String: String] = [:]
        for day in schedule.days {
            for block in day.blocks {
                for id in (block.caseID.map { [$0] } ?? []) + (block.alsoCaseIDs ?? []) {
                    sitting[id] = day.date
                }
                guard let ids = block.caseMCIDs, !ids.isEmpty else { continue }
                XCTAssertEqual(block.questionSource, .app, block.label)
                XCTAssertFalse(block.isCommute, block.label)
                XCTAssertNil(block.caseID, block.label)
                XCTAssertEqual(block.minutes, 60, block.label)
                XCTAssertLessThanOrEqual(day.date, "2026-12-31", block.label)
                var choice = 0
                for id in ids {
                    XCTAssertNil(pulled[id], "\(id) pulled on \(pulled[id] ?? "") and \(day.date)")
                    pulled[id] = day.date
                    let study = try XCTUnwrap(content.caseStudy(id: id), id)
                    choice += study.questions.filter { $0.type == .mc }.count
                }
                XCTAssertGreaterThan(choice, 0, block.label)
                XCTAssertLessThanOrEqual(choice * 3, 63, "\(day.date) \(block.label)")
            }
        }
        let bank = content.questionBank?.topics.flatMap(\.cases) ?? []
        for study in bank where study.questions.contains(where: { $0.type == .mc }) {
            let sat = try XCTUnwrap(sitting[study.id], study.id)
            if sat > "2026-12-31" {
                XCTAssertNotNil(pulled[study.id], "\(study.id) sat \(sat) with its MC not pulled forward")
            } else {
                XCTAssertNil(pulled[study.id], "\(study.id) is already sat by \(sat)")
            }
        }
        XCTAssertEqual(pulled.count, 33)
    }

    func testScheduleBlockReadingIDDecodes() throws {
        let json = """
        {
          "start": "06:00",
          "label": "D3: B5-M4 Asset Manager Code of Professional Conduct",
          "minutes": 120,
          "kind": "deep3",
          "book": 5,
          "reading_id": "asset_manager_code_of_professional_conduct"
        }
        """.data(using: .utf8)!
        let block = try JSONDecoder().decode(ScheduleBlock.self, from: json)
        XCTAssertEqual(block.readingID, "asset_manager_code_of_professional_conduct")
        XCTAssertEqual(block.book, 5)
    }

    func testScheduleBlockTitlesDropProductionCodes() {
        XCTAssertEqual(
            StudyDisplay.stripPlanCode("D3: B1-M1 Capital Market Expectations I"),
            "Capital Market Expectations I"
        )
        XCTAssertEqual(
            StudyDisplay.stripPlanCode("MM Video: B4-M2 Swaps, Forwards & Futures"),
            "Swaps, Forwards & Futures"
        )
        XCTAssertEqual(
            StudyDisplay.stripPlanCode("MM Q: B2-M1 Overview of Equity PM"),
            "Overview of Equity PM"
        )
        XCTAssertEqual(StudyDisplay.stripPlanCode("Foster"), "Foster")
    }

    // MARK: - What a block is

    private func block(_ json: String) throws -> ScheduleBlock {
        try JSONDecoder().decode(ScheduleBlock.self, from: Data(json.utf8))
    }

    /// The bank sizes are read off two dashboards by hand, so the file has to
    /// agree with itself: the modules sum to the totals each dashboard shows.
    func testExternalBankCountsAddUpToTheDashboards() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")
        let banks = try XCTUnwrap(content.externalBanks, "external_banks.json did not load")
        let master = try XCTUnwrap(content.losMaster)

        let readings = master.areas.flatMap(\.readings).map(\.id)
        XCTAssertEqual(Set(banks.cfaInstitute.byReading.keys), Set(readings),
                       "every reading needs a Learning Ecosystem count, even if it is zero")

        // Per book, as the dashboard prints them.
        let expected = [
            "asset_allocation": 190,
            "portfolio_construction": 172,
            "performance_measurement": 133,
            "derivatives_and_risk_management": 138,
            "ethical_and_professional_standards": 187,
            "portfolio_management_pathway": 295,  // 306 less the endowment module's 11
        ]
        for area in master.areas {
            let modules = area.readings.reduce(0) { $0 + (banks.cfaInstitute.byReading[$1.id] ?? 0) }
            let extras = banks.cfaInstitute.extras.filter { $0.areaID == area.id }
                .reduce(0) { $0 + $1.questions }
            XCTAssertEqual(modules + extras, expected[area.id], area.id)
        }
        // 1,126 and 626 on the dashboards; the endowment case study's 11 and
        // 11 left the app with it on 8 December 2026 (the SWF module has none).
        XCTAssertEqual(banks.cfaInstitute.total, 1115)
        XCTAssertEqual(expected.values.reduce(0, +), 1115)

        XCTAssertEqual(banks.meldrum.byBook.values.reduce(0, +), banks.meldrum.total)
        XCTAssertEqual(banks.meldrum.total, 1577)
        XCTAssertEqual(banks.endOfChapter?.total, 615, "end-of-chapter counts from the 2027 volumes")
    }

    func testBlockSizingArithmetic() {
        XCTAssertEqual(PlanExercise.capacity(minutes: 60, secondsEach: 45), 80)
        XCTAssertEqual(PlanExercise.capacity(minutes: 35, secondsEach: 45), 46)
        XCTAssertEqual(PlanExercise.capacity(minutes: 60, secondsEach: 0), 0)

        XCTAssertEqual(PlanExercise.rounded(46), 45, "a pace is not precise to the unit")
        XCTAssertEqual(PlanExercise.rounded(73), 75)
        XCTAssertEqual(PlanExercise.rounded(12), 12, "small counts are exact")

        XCTAssertEqual(PlanExercise.paceLabel(45), "45 s each")
        XCTAssertEqual(PlanExercise.paceLabel(180), "3 min each")

        XCTAssertEqual(PlanExercise.sitting(available: nil, minutes: 60, secondsEach: 49),
                       "about 75 at 49 s each")
        XCTAssertEqual(PlanExercise.sitting(available: 200, minutes: 60, secondsEach: 45),
                       "about 80 at 45 s each")
        XCTAssertEqual(PlanExercise.sitting(available: 3, minutes: 60, secondsEach: 180), "all 3",
                       "a block that outlasts the pool says so instead of quoting a rate")
        XCTAssertEqual(PlanExercise.sitting(available: 1, minutes: 60, secondsEach: 180), "the 1 question")
    }

    /// Every question block from the start of phase 1 says where it is
    /// answered and how big it is. A block with a source and nothing else is
    /// what the plan used to show.
    func testEveryQuestionBlockSaysWhatItIs() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        var described = 0
        for day in schedule.days where day.date >= "2026-12-05" {
            for block in day.blocks {
                let exercise = PlanExercise.describe(block, content: content, attempted: [])
                switch block.kind {
                case .questions, .listen:
                    let found = try XCTUnwrap(exercise, "\(day.date) \(block.label) has no exercise line")
                    XCTAssertNotNil(found.howMuch, "\(day.date) \(block.label) names a source and no size")
                    described += 1
                default:
                    XCTAssertNil(exercise, "\(block.label) is not a question sitting")
                }
            }
        }
        XCTAssertGreaterThan(described, 250)
    }

    func testAMeldrumBlockGivesItsPaceAndItsBookSize() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        let mm = try block(#"{"start":"08:00","label":"MM Q: B4 Options Strategies","minutes":60,"kind":"questions","book":4,"reading_id":"options_strategies","question_source":"mm"}"#)
        let exercise = try XCTUnwrap(PlanExercise.describe(mm, content: content, attempted: []))
        XCTAssertEqual(exercise.line,
                       "Mark Meldrum question bank · about 75 at 49 s each · Book 4 holds 175")
    }

    /// A thin module does not fill an hour, and the label has to say so:
    /// three questions, then where the rest of the hour's questions are.
    func testACFAInstituteBlockOnAThinModuleSaysSo() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        let thin = try block(#"{"start":"08:00","label":"CFAI Q: B5 Standard VII","minutes":60,"kind":"questions","book":5,"reading_id":"guidance_standard_vii_responsibilities","question_source":"cfai"}"#)
        XCTAssertEqual(
            PlanExercise.describe(thin, content: content, attempted: [])?.line,
            "CFA Institute · Learning Ecosystem · all 3 in this module · then Combined Practice Ethics Item Sets (82)"
        )

        let full = try block(#"{"start":"08:00","label":"CFAI Q: B4 Options Strategies","minutes":60,"kind":"questions","book":4,"reading_id":"options_strategies","question_source":"cfai"}"#)
        XCTAssertEqual(
            PlanExercise.describe(full, content: content, attempted: [])?.line,
            "CFA Institute · Learning Ecosystem · about 20 at 3 min each · 42 in this module"
        )
    }

    /// No block is sent to the books for a module with no practice problems.
    func testNoEndOfChapterBlockLandsOnAnEmptyModule() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")
        let counts = try XCTUnwrap(content.externalBanks?.endOfChapter).byReading
        for day in schedule.days {
            for block in day.blocks where block.questionSource == .eoc {
                // "WEAK: lowest-scoring reading" names no module in advance:
                // you work the books' problems for whichever reading is
                // weakest on the day. Phase 4 is all WEAK blocks, and 2 of
                // them are end-of-chapter since 6 December.
                guard let readingID = block.readingID else {
                    XCTAssertTrue(block.label.hasPrefix("WEAK"), "\(day.date) \(block.label): no module")
                    continue
                }
                XCTAssertGreaterThan(counts[readingID] ?? 0, 0,
                                     "\(day.date) \(block.label): no problems in that module")
            }
        }
    }

    /// No block is sent to CFA Institute's bank for a module that has no
    /// questions there. The SWF case study was the one such module until it
    /// left the app on 8 December 2026.
    func testNoCFAInstituteBlockLandsOnAnEmptyModule() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")
        let counts = try XCTUnwrap(content.externalBanks).cfaInstitute.byReading

        for day in schedule.days where day.date >= "2026-12-05" {
            for block in day.blocks where block.questionSource == .cfai {
                guard let readingID = block.readingID else { continue }
                XCTAssertGreaterThan(counts[readingID] ?? 0, 0,
                                     "\(day.date) \(block.label): nothing on that site to answer")
            }
        }
    }

    /// An app drill block counts what is left, and a commute leg counts only
    /// what a phone can serve.
    func testAnAppDrillBlockCountsWhatIsAvailableAndUnseen() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        let readingID = "options_strategies"
        let all = try XCTUnwrap(content.drillBundle(forReading: readingID)).drills.flatMap(\.questions)
        let phone = all.filter(\.isPhoneFriendly)
        XCTAssertLessThan(phone.count, all.count, "this reading should have calculator drills")

        let desk = try block(#"{"start":"08:00","label":"App Q: B4 Options Strategies","minutes":60,"kind":"questions","book":4,"reading_id":"options_strategies","question_source":"app"}"#)
        let fresh = try XCTUnwrap(PlanExercise.describe(desk, content: content, attempted: [])?.line)
        XCTAssertTrue(fresh.hasPrefix("This app · drills · "), fresh)
        XCTAssertTrue(fresh.contains("\(all.count) available (\(all.count - phone.count) need a calculator), \(all.count) unseen"), fresh)

        let one = try XCTUnwrap(all.first?.id)
        let later = try XCTUnwrap(PlanExercise.describe(desk, content: content, attempted: [one, "not_a_question"])?.line)
        XCTAssertTrue(later.contains(", \(all.count - 1) unseen"), later)

        let leg = try block(#"{"start":"07:15","label":"Commute out: Options Strategies","minutes":35,"kind":"questions","book":4,"reading_id":"options_strategies","question_source":"app","commute":true}"#)
        let train = try XCTUnwrap(PlanExercise.describe(leg, content: content, attempted: [])?.line)
        XCTAssertTrue(train.hasPrefix("This app · phone drills · "), train)
        XCTAssertTrue(train.contains("\(phone.count) available, \(phone.count) unseen"), train)
        XCTAssertFalse(train.contains("calculator"), "a leg's pool already excludes them")
    }

    func testCaseListeningAndWeakBlocksAreDescribed() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        let sitting = try XCTUnwrap(
            schedule.days.flatMap(\.blocks).first { $0.caseID != nil }
        )
        let caseLine = try XCTUnwrap(PlanExercise.describe(sitting, content: content, attempted: [])?.line)
        XCTAssertTrue(caseLine.hasPrefix("This app · case · "), caseLine)
        XCTAssertTrue(caseLine.contains("essay"), caseLine)
        XCTAssertTrue(caseLine.contains("points"), caseLine)

        let listening = try block(#"{"start":"07:15","label":"Commute out: X","minutes":35,"kind":"listen","reading_id":"x","commute":true}"#)
        XCTAssertEqual(PlanExercise.describe(listening, content: content, attempted: [])?.line,
                       "Audio episode · 35 min, nothing to answer")

        let weak = try block(#"{"start":"06:00","label":"WEAK: lowest-scoring reading","minutes":60,"kind":"questions","question_source":"app"}"#)
        XCTAssertEqual(PlanExercise.describe(weak, content: content, attempted: [])?.line,
                       "This app · drills on your weakest reading · about 80 at 45 s each")

        let mock = try block(#"{"start":"06:00","label":"MOCK: Practice Exam","minutes":360,"kind":"mock"}"#)
        XCTAssertNil(PlanExercise.describe(mock, content: content, attempted: []))
    }

    // MARK: - Block titles: "Source - Book # - Reading"

    func testAQuestionBlockTitleIsSourceBookAndReading() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        func title(_ json: String) throws -> String {
            StudyDisplay.scheduleBlockTitle(try block(json), content: content)
        }
        XCTAssertEqual(
            try title(#"{"start":"06:00","label":"App Q: B1 Capital Market Expectations, Part 1","minutes":60,"kind":"questions","book":1,"reading_id":"capital_market_expectations_part_1_framework_and_macro_considerations","question_source":"app"}"#),
            "CFA App - Book 1 - CME pt 1"
        )
        XCTAssertEqual(
            try title(#"{"start":"08:00","label":"MM Q: B4 Options Strategies","minutes":60,"kind":"questions","book":4,"reading_id":"options_strategies","question_source":"mm"}"#),
            "Mark Meldrum - Book 4 - Options strategies"
        )
        XCTAssertEqual(
            try title(#"{"start":"08:00","label":"CFAI Q: B3 GIPS","minutes":60,"kind":"questions","book":3,"reading_id":"overview_of_the_global_investment_performance_standards","question_source":"cfai"}"#),
            "CFAI Learning Ecosystem - Book 3 - GIPS"
        )
        XCTAssertEqual(
            try title(#"{"start":"08:00","label":"EOC: B6 Yield Curve Strategies","minutes":60,"kind":"questions","book":6,"reading_id":"yield_curve_strategies","question_source":"eoc"}"#),
            "CFA EOC - Book 6 - Yield curve strategies"
        )
        XCTAssertEqual(
            try title(#"{"start":"06:00","label":"App Q: B5 Standards I and II","minutes":60,"kind":"questions","book":5,"reading_id":"guidance_standard_i_professionalism","also_covers":["guidance_standard_ii_integrity_capital_markets"],"question_source":"app"}"#),
            "CFA App - Book 5 - Standard I + Standard II"
        )
        XCTAssertEqual(
            try title(#"{"start":"06:00","label":"WEAK: lowest-scoring reading","minutes":60,"kind":"questions","question_source":"cfai"}"#),
            "CFAI Learning Ecosystem - Weakest reading"
        )
        // Not a question sitting: keeps the old reading-name title.
        XCTAssertEqual(
            try title(#"{"start":"06:00","label":"MOCK: Deep 3 Practice Exam 1","minutes":360,"kind":"mock"}"#),
            "MOCK: Deep 3 Practice Exam 1"
        )
    }

    /// Every reading a question block points at has a short name, so no
    /// block falls back to a forty-word module title.
    func testEveryScheduledReadingHasAShortTitleName() {
        for day in schedule.days {
            for block in day.blocks where block.kind == .questions {
                for id in block.readingIDs {
                    XCTAssertNotNil(StudyDisplay.readingTitleNames[id],
                                    "\(day.date) \(block.label): no short name for \(id)")
                }
            }
        }
    }

    // MARK: - End-of-chapter questions

    func testEndOfChapterCountsCoverEveryModule() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")
        let banks = try XCTUnwrap(content.externalBanks)
        let eoc = try XCTUnwrap(banks.endOfChapter, "end-of-chapter counts are in the file")
        XCTAssertEqual(Set(eoc.byReading.keys), Set(banks.cfaInstitute.byReading.keys),
                       "one count per module, keyed like the CFA Institute bank")
        XCTAssertEqual(eoc.byReading.values.reduce(0, +), eoc.total)
        XCTAssertEqual(eoc.total, 615)
    }

    func testAnEndOfChapterBlockSaysHowManyAreInTheModule() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        let full = try block(#"{"start":"08:00","label":"EOC: B4 Options Strategies","minutes":60,"kind":"questions","book":4,"reading_id":"options_strategies","question_source":"eoc"}"#)
        XCTAssertEqual(full.questionSource, .eoc)
        XCTAssertEqual(PlanExercise.describe(full, content: content, attempted: [])?.line,
                       "CFA curriculum · end-of-chapter · about 20 at 3 min each · 23 in this module")

        let thin = try block(#"{"start":"08:00","label":"EOC: B5 Standard VII","minutes":60,"kind":"questions","book":5,"reading_id":"guidance_standard_vii_responsibilities","question_source":"eoc"}"#)
        XCTAssertEqual(PlanExercise.describe(thin, content: content, attempted: [])?.line,
                       "CFA curriculum · end-of-chapter · all 3 in this module")

        XCTAssertEqual(BlockSourceBadge.text(for: .eoc), "EOC")
        XCTAssertFalse(ScheduleBlockSource.eoc.isAnsweredInThisApp)
    }
}
