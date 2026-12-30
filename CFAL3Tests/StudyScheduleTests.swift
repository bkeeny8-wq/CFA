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
        // 29-31 December became 9-hour days. 624.67 since 20 December 2026,
        // when Brandon's new availability grid rebuilt everything from the
        // 21st (scripts/rebuild_written_plan.py): 10-hour weekends, holidays
        // and four days off, one desk hour plus an hour of commute on workdays.
        // 628.67 since 24 December, when his four days off were fixed.
        XCTAssertEqual(schedule.totalPlannedHours, 628.92, accuracy: 0.01)
        let summed = schedule.days.reduce(0.0) { $0 + $1.hours }
        XCTAssertEqual(summed, 628.92, accuracy: 0.01)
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
        // 392 until the 21 December rebuild around written work, 401 until
        // 28-31 December became workdays again (24 December), 377 until the
        // practice exams were spaced a weekend apart and Jan 8 and Jan 22
        // became days off work.
        // 390 until his unexpected time off on 29-31 December went in.
        // 405 until Dec 31 went to four topics in real time (30 December).
        // 400 until 30 December 2026, when the plan went to one week at a
        // time: after 3 January only the practice exams and their reviews.
        // 226 until 31 December became nine one-hour written cases
        // (30 December, evening).
        XCTAssertEqual(plan.count, 231, "164 planned blocks plus 67 commute legs")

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
        // 20 December 2026: rebuilt from the 21st around written work. Every
        // app block from then is a written case session (two hours on a long
        // day, holding two cases), and no commute leg answers questions.
        // 96 until 31 December became nine written cases in the app.
        XCTAssertEqual(sources.filter { $0 == .app }.count, 105)
        // Meldrum 51, CFAI 75, EOC 30 until 6 December: phases 3 and 4 gave
        // 8 Meldrum blocks to CFAI and EOC (4 each), then the three added
        // Christmas-week hours went 2 to CFAI and 1 to EOC.
        // 40 until 29-31 December, which added Meldrum time on the weakest
        // readings; 31 December itself is learning blocks (concept, worked
        // example, Meldrum questions on it), not counted as a bank sitting.
        XCTAssertEqual(sources.filter { $0 == .mm }.count, 32)
        // 77 until 28-31 December became workdays (24 December 2026): the
        // lost desk hours came out of CFA Institute's bank; 51 until two
        // more days off work (Jan 8, Jan 22) won most of them back.
        XCTAssertEqual(sources.filter { $0 == .cfai }.count, 26)
        XCTAssertEqual(sources.filter { $0 == .eoc }.count, 14)

        // Until 20 December a commute leg was this app's drills, the only
        // bank that works on a phone with no calculator, or the reading's
        // audio episode, 35 minutes each way. From the 21st a leg is 30
        // minutes of review: an episode out, a video or flashcards back.
        let commute = plan.filter(\.isCommute)
        XCTAssertEqual(commute.count, 67)
        XCTAssertEqual(commute.filter { $0.minutes == 35 }.count, 56)
        XCTAssertEqual(commute.filter { $0.minutes == 30 }.count, 11)
        for block in commute {
            XCTAssertNotNil(block.readingID, block.label)
            switch block.kind {
            case .listen, .review, .video:
                XCTAssertNil(block.questionSource, block.label)
            default:
                XCTAssertEqual(block.kind, .questions, block.label)
                XCTAssertEqual(block.questionSource, .app, block.label)
                XCTAssertEqual(block.minutes, 35, "\(block.label): question legs ended on 20 December")
            }
        }
        XCTAssertEqual(commute.filter { $0.kind == .listen }.count, 16)
        // 21 December 2026: the ride home is Meldrum's video on the desk
        // reading, except on Ethics days, when it is the app's flashcards.
        XCTAssertEqual(commute.filter { $0.kind == .review }.count, 2)
        XCTAssertEqual(commute.filter { $0.kind == .video }.count, 3)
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
        // 34 (31 episode legs plus the 3 former case-study legs) until the
        // 21 December rebuild: 10 of those were still to come and every
        // workday since has one episode leg out, 31 of them.
        XCTAssertEqual(listening, 16, "10 legs 4-20 December plus 6 from the 21st to 3 January")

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
        XCTAssertEqual(labelled.filter { $0 == "Commute out" }.count, 34)
        XCTAssertEqual(labelled.filter { $0 == "Commute back" }.count, 33, "29 December: home from 3 PM")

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
    ///
    /// 20 December 2026: the one exception is a written case session from the
    /// 21st. Two cases with their essays written and graded take two hours,
    /// and splitting them at the hour would cut a vignette in half. A session
    /// is 90 or 120 minutes; everything else at the desk is still an hour.
    func testEveryDeskQuestionBlockIsOneHour() {
        let plan = schedule.days.filter { $0.date >= "2026-11-06" }.flatMap(\.blocks)
        let desk = plan.filter { $0.kind == .questions && !$0.isCommute }
        let sessions = schedule.days.filter { $0.date >= "2026-12-21" }
            .flatMap(\.blocks).filter { $0.caseID != nil && $0.minutes != 60 }
        XCTAssertEqual(desk.filter { $0.minutes == 60 }.count + sessions.count, desk.count,
                       "a desk question block is an hour: " +
                       desk.filter { $0.minutes != 60 && $0.caseID == nil }.map(\.label).joined(separator: ", "))
        XCTAssertGreaterThan(desk.count, 100)
        XCTAssertEqual(sessions.count, 3)
        for block in sessions {
            XCTAssertTrue([90, 120].contains(block.minutes), block.label)
        }

        // Nothing longer than an hour survives except the four exempt kinds
        // and the written sessions.
        for block in plan where block.minutes > 60 && block.caseID == nil {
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
            // From 21 December the ride home is flashcards on the morning's
            // desk reading, and the ride out an audio episode on any reading.
            if day.date >= "2026-12-21" {
                for leg in day.blocks where leg.isCommute && leg.kind == .review {
                    XCTAssertEqual(leg.readingID, desk.first,
                                   "\(day.date) flashcards are not on the morning's reading")
                }
                continue
            }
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
        XCTAssertEqual(commuteDays.count, 34)

        for day in commuteDays {
            // Two 35-minute legs until 20 December, two 30-minute ones since.
            // 29 December he went home at 3 PM, so it has only the ride in.
            let legs = day.date == "2026-12-29" ? 30 : day.date >= "2026-12-21" ? 60 : 70
            XCTAssertEqual(day.commuteMinutes, legs, day.date)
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

        // From 4 January a day can hold hours with no blocks yet (planned
        // each Sunday), or only its practice exam: desk time is what is
        // planned, never more than the day has.
        for day in schedule.days where !day.hasCommute && day.date > "2027-01-03" {
            XCTAssertLessThanOrEqual(day.deskHours, day.hours, day.date)
        }
        for day in schedule.days where !day.hasCommute && day.date <= "2027-01-03" {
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
    /// reviewed. They all landed before February until 24 December 2026,
    /// when Dec 28-31 became workdays and the papers were spaced a weekend
    /// apart: the last now sits on 13 February, a week out. Since 21 December every paper sits on a
    /// 10-hour day and is marked that afternoon, except Mark Meldrum's two,
    /// which come back graded about a week later: their review is on the
    /// first free 10-hour day at least seven days on.
    /// Each miss is tagged knowledge gap or format trap.
    func testSixPracticeExamsAreSatAndReviewedBeforeFebruary() throws {
        let mocks = schedule.days
            .filter { $0.date >= "2026-11-06" }
            .flatMap { day in day.blocks.filter { $0.kind == .mock }.map { (day.date, $0) } }
        XCTAssertEqual(mocks.count, 6)
        XCTAssertEqual(Set(mocks.map(\.0)).count, 6, "two papers sat on one day")
        // Brandon, 24 December 2026: back-to-back papers leave no time to
        // review, so from the 21st they sit a week apart.
        let since = mocks.map(\.0).filter { $0 >= "2026-12-21" }.sorted()
        for (a, b) in zip(since, since.dropFirst()) {
            let first = try XCTUnwrap(ScheduleDates.parse(a))
            let second = try XCTUnwrap(ScheduleDates.parse(b))
            let gap = Calendar.current.dateComponents([.day], from: first, to: second).day ?? 0
            XCTAssertGreaterThanOrEqual(gap, 7, "\(a) and \(b)")
        }

        for (date, block) in mocks {
            XCTAssertEqual(block.minutes, 360, "\(date) is not a full sitting")
            XCTAssertLessThan(date, "2027-02-14", "\(date) leaves no time to act on it")

            let sameDay = try XCTUnwrap(schedule.day(forKey: date))
            XCTAssertEqual(sameDay.hours, 10, date)
            let name = block.label.replacingOccurrences(of: "MOCK: ", with: "")
            let reviewed = schedule.days.filter { day in
                day.date >= date && day.blocks.contains {
                    $0.kind == .review && $0.label.hasPrefix("REVIEW: \(name)") && $0.label.contains("format trap")
                }
            }.map(\.date)
            XCTAssertEqual(reviewed.count, 1, "\(date) \(name) reviewed on \(reviewed)")
            let on = try XCTUnwrap(reviewed.first)
            if !name.hasPrefix("Mark Meldrum") {
                XCTAssertEqual(on, date, name)
            } else {
                let sat = try XCTUnwrap(ScheduleDates.parse(date))
                let back = try XCTUnwrap(ScheduleDates.parse(on))
                let days = Calendar.current.dateComponents([.day], from: sat, to: back).day ?? 0
                XCTAssertTrue((7...14).contains(days), "\(name) reviewed \(days) days after it is sat")
                XCTAssertEqual(schedule.day(forKey: on)?.hours, 10, on)
            }
        }
    }

    /// Christmas, then back to work: 25-27 December are rest days and 28-31
    /// December are ordinary workdays (they were days off until 24 December
    /// 2026). Deep 3 Practice Exam 1 moved off the 28th to Sat 9 January,
    /// a week after Meldrum's first paper, and is marked that afternoon.
    func testChristmasWeek() throws {
        for date in ["2026-12-25", "2026-12-26", "2026-12-27"] {
            let day = try XCTUnwrap(schedule.day(forKey: date))
            XCTAssertTrue(day.isRestDay, date)
        }
        // 29 December he was off from 3 PM, and 30-31 December all day.
        for (date, hours, commute) in [("2026-12-28", 2.0, true), ("2026-12-29", 5.5, true),
                                       ("2026-12-30", 7.5, false), ("2026-12-31", 9.25, false)] {
            let day = try XCTUnwrap(schedule.day(forKey: date))
            XCTAssertEqual(day.hasCommute, commute, date)
            XCTAssertEqual(day.hours, hours, accuracy: 0.001, date)
            XCTAssertFalse(day.blocks.contains { $0.kind == .mock }, date)
        }
        let exam = try XCTUnwrap(schedule.day(forKey: "2027-01-09"))
        XCTAssertEqual(exam.blocks.map(\.kind), [.mock, .review])
        XCTAssertEqual(exam.blocks.first?.label, "MOCK: Deep 3 Practice Exam 1")
        XCTAssertEqual(exam.hours, 10)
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
        // Over 100 until 21 December 2026, when the commute stopped
        // answering questions: only the drill blocks through the 20th remain.
        XCTAssertEqual(viaDrills, 83)
        // 49 until the 21 December rebuild: 7 named sittings 6-20 December,
        // then 41 written sittings from the 21st, each named for its first case.
        XCTAssertEqual(viaNamedCase, 22, "7 sittings through 20 December, then every app block 21 December-3 January, 9 of them on the 31st")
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

        // 20 December 2026: everything from the 21st was rebuilt around
        // written work. Counted in blocks, and a written session is one block
        // of two hours, so the app's share of the TIME is larger than this:
        // 13.5 of the 23.5 question hours, 20 December to 10 January, are
        // case writing (28-31 December are workdays again since 24 December;
        // early January's desk hours write one short case each).
        // 29-31 December (time off, 30 December) brought Meldrum forward.
        // 31 December (set 30 December) is nine written cases, an hour or
        // less each: 22 of the 32 question hours are now case writing.
        let essayRamp = desk("2026-12-20", "2027-01-10")
        XCTAssertEqual(essayRamp.count, 30)
        XCTAssertEqual(share(essayRamp, .app), 20.0 / 30, accuracy: 0.02)
        XCTAssertEqual(share(essayRamp, .mm), 3.0 / 30, accuracy: 0.02)
        XCTAssertEqual(share(essayRamp, .cfai), 4.0 / 30, accuracy: 0.02)
        XCTAssertEqual(share(essayRamp, .eoc), 3.0 / 30, accuracy: 0.02)

        // 30 December 2026: from 4 January the plan is set one week at a
        // time, so no question block is planned yet after 3 January.
        XCTAssertEqual(desk("2027-01-04", "2027-02-19").count, 0)
        let examSlant = desk("2027-01-04", "2027-01-31")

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
    ///
    /// Counted separately before and from 21 December 2026. None of the
    /// sittings named 6-20 December was sat, so the rebuild names every case
    /// again from the 21st; the old days are history and stay as they were.
    func testEveryCaseSittingIsARealEssayCaseSatOnce() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        var before: [String: String] = [:]
        var since: [String: String] = [:]
        for day in schedule.days {
            for block in day.blocks {
                guard let caseID = block.caseID else { continue }
                let rebuilt = day.date >= "2026-12-21"
                let seen = rebuilt ? since : before
                XCTAssertNil(seen[caseID], "\(caseID) is scheduled on \(seen[caseID] ?? "") and \(day.date)")
                if rebuilt { since[caseID] = day.date } else { before[caseID] = day.date }

                XCTAssertEqual(block.questionSource, .app, block.label)
                XCTAssertFalse(block.isCommute, "\(day.date): an essay sitting is not phone work")
                // An essays-only sitting (31 December) is one case's written
                // questions in an hour or less.
                if block.essaysOnly == true {
                    XCTAssertTrue(rebuilt && block.minutes <= 60, block.label)
                } else {
                    XCTAssertTrue(rebuilt ? [60, 90, 120].contains(block.minutes) : block.minutes == 60, block.label)
                }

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
        XCTAssertEqual(before.count, 7)
        XCTAssertEqual(since.count, 15)
    }

    /// Every study day from 6 December to the end of the final phase opens
    /// with due reviews. On 5 December 464 of 830 review cards were due and 29
    /// of 241 misses had been retried. Mutation: drop the note from one day.
    ///
    /// Ends on 20 December 2026. From the 21st the commute is review only
    /// and every desk minute is written or calculation work, so the days say
    /// that instead: see testFromDecember21TheCommuteIsReviewOnly.
    func testEveryStudyDayStartsWithDueReviews() {
        let days = schedule.days.filter {
            $0.date >= "2026-12-06" && $0.date <= "2026-12-20"
                && $0.blocks.contains { $0.kind == .questions }
        }
        XCTAssertEqual(days.count, 15)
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
    ///
    /// 20 December 2026: none of the cases was sat yet, so from the 21st
    /// every case is named again, in two-hour written sessions on long days.
    /// Sized at 12 minutes an essay (written, then graded against the answer)
    /// and 2.5 a multiple-choice question; a session never runs past its
    /// block. The 13 cases named 6-20 December come first, all by 17 January.
    /// Mutation: list one case on two blocks.
    func testEveryBankCaseIsScheduledOnceWithinTheHour() throws {
        let content = ContentLoader()
        content.load()
        try XCTSkipIf(content.loadError != nil, content.loadError ?? "")

        func minutes(_ id: String, essaysOnly: Bool = false) throws -> Double {
            let study = try XCTUnwrap(content.caseStudy(id: id), id)
            return study.questions.reduce(0) { $0 + ($1.type == .essay ? 12 : essaysOnly ? 0 : 2.5) }
        }
        var missed: Set<String> = []
        var seen: [String: String] = [:]
        for day in schedule.days where day.date < "2026-12-21" {
            for block in day.blocks where day.date >= "2026-12-06" {
                missed.formUnion((block.caseID.map { [$0] } ?? []) + (block.alsoCaseIDs ?? []))
            }
        }
        XCTAssertEqual(missed.count, 13)
        for day in schedule.days where day.date >= "2026-12-21" {
            for block in day.blocks {
                let ids = (block.caseID.map { [$0] } ?? []) + (block.alsoCaseIDs ?? [])
                if !(block.alsoCaseIDs ?? []).isEmpty {
                    XCTAssertEqual(block.questionSource, .app, block.label)
                    XCTAssertFalse(block.isCommute, block.label)
                }
                var used = 0.0
                for id in ids {
                    XCTAssertNil(seen[id], "\(id) on \(seen[id] ?? "") and \(day.date)")
                    seen[id] = day.date
                    used += try minutes(id, essaysOnly: block.essaysOnly == true)
                }
                XCTAssertLessThanOrEqual(used, Double(block.minutes), "\(day.date) \(block.label)")
            }
        }
        let bank = content.questionBank?.topics.flatMap(\.cases).map(\.id) ?? []
        // 71 until the Karelia and Ridgewood cases left on 8 December 2026.
        XCTAssertEqual(bank.count, 69)
        // 30 December 2026: the plan goes one week at a time. 8 cases sit on
        // it through 3 January; the other 61 are in calendar/backlog.md,
        // written work first, pulled in each Sunday.
        // 8 until 31 December became nine written cases (essays only; their
        // multiple choice stays in the backlog).
        XCTAssertEqual(seen.count, 17)
        XCTAssertEqual(bank.filter { seen[$0] == nil }.count, 52)
        XCTAssertEqual(missed.filter { seen[$0] != nil }.count, 5)
        for (id, date) in seen {
            XCTAssertLessThanOrEqual(date, "2027-01-03", "\(id) is planned past the current week")
        }
    }

    /// 12 December 2026: every case multiple-choice question was to be
    /// answered by 31 December, in case-MC blocks pulled forward of each
    /// case's own sitting. The four such blocks of 19-20 December went
    /// unsat, and from the 21st each case is sat whole (MC and essays
    /// together), so case-MC blocks are history: none after 20 December.
    func testCaseMultipleChoiceBlocksEndedOnDecember20() throws {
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
                XCTAssertLessThanOrEqual(day.date, "2026-12-20", block.label)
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
        // Every case's multiple choice now comes with its own sitting.
        let bank = content.questionBank?.topics.flatMap(\.cases) ?? []
        for study in bank {
            XCTAssertNotNil(sitting[study.id], "\(study.id) is never sat")
        }
        XCTAssertEqual(pulled.count, 16)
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
        XCTAssertGreaterThan(described, 80)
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

    // MARK: - 21 December 2026: written work, review-only commute

    private var rebuilt: [ScheduleDay] {
        schedule.days.filter { $0.date >= "2026-12-21" && $0.date < "2027-02-20" }
    }

    /// Brandon, 20 December 2026: the commute is for review (audio episodes,
    /// flashcards), never questions. Every workday is one desk hour at 06:00,
    /// an episode on the 30-minute ride out and flashcards on the ride back,
    /// on the reading the desk hour worked. Mutation: make a leg drills.
    func testFromDecember21TheCommuteIsReviewOnly() throws {
        var workdays = 0
        for day in rebuilt {
            let legs = day.blocks.filter(\.isCommute)
            for leg in legs {
                XCTAssertNil(leg.questionSource, "\(day.date) \(leg.label) answers questions on the train")
                XCTAssertEqual(leg.minutes, 30, leg.label)
            }
            // 29 December: home from 3 PM, so only the ride in, then a
            // half day at the desk.
            guard !legs.isEmpty, day.date != "2026-12-29" else { continue }
            workdays += 1
            let desk = day.blocks.filter { !$0.isCommute }
            XCTAssertEqual(desk.count, 1, day.date)
            XCTAssertEqual(desk.first?.start, "06:00", day.date)
            XCTAssertEqual(desk.first?.minutes, 60, day.date)

            let out = try XCTUnwrap(legs.first { $0.kind == .listen }, "\(day.date) has no audio leg")
            XCTAssertEqual(out.start, "07:30")
            XCTAssertEqual(StudyDisplay.scheduleKindLabel(out), "Commute out")
            // Home: Meldrum's video on the desk reading. Every deck outside
            // Ethics is a third formula cards, mental arithmetic on a train,
            // so flashcards ride home only on Ethics days.
            let back = try XCTUnwrap(legs.first { $0.kind == .review || $0.kind == .video },
                                     "\(day.date) has no ride-home leg")
            XCTAssertEqual(back.start, "18:30")
            XCTAssertEqual(StudyDisplay.scheduleKindLabel(back), "Commute back")
            if desk.first?.book == 5 {
                XCTAssertEqual(back.kind, .review, day.date)
                XCTAssertTrue(back.label.contains("App flashcards"), back.label)
            } else {
                XCTAssertEqual(back.kind, .video, day.date)
                XCTAssertTrue(back.label.contains("Meldrum video"), back.label)
            }
            XCTAssertNotNil(back.readingID)
            XCTAssertEqual(back.readingID, desk.first?.readingID, day.date)
            XCTAssertEqual(legs.count, 2, day.date)
            XCTAssertNil(PlanExercise.describe(back, content: ContentLoader(), attempted: []),
                         "a ride-home leg is not a question sitting")
        }
        XCTAssertEqual(workdays, 5, "21-24 and 28 December; from 4 January planned weekly")
    }

    /// His availability grid, day by day: 10 hours (06:00-12:00, 13:00-17:00)
    /// on weekends, holidays and days off work; off on 25-27 December,
    /// 1 January and 5-6 February; 2.5 hours on 4 and 7 February. His four
    /// days off work (fixed 24 December: Jan 19, Jan 25, Feb 11, Feb 12) are
    /// 10-hour days; the eve of the exam is a workday with one light hour.
    func testFromDecember21TheGridIsFollowed() throws {
        let off = ["2026-12-25", "2026-12-26", "2026-12-27", "2027-01-01", "2027-02-05", "2027-02-06"]
        for date in off {
            XCTAssertTrue(try XCTUnwrap(schedule.day(forKey: date)).isRestDay, date)
        }
        // The hours stay on every day after 3 January, so each week's plan
        // knows what it has to fill.
        XCTAssertEqual(schedule.day(forKey: "2027-02-04")?.hours, 2.5)
        XCTAssertEqual(schedule.day(forKey: "2027-02-07")?.hours, 2.5)
        XCTAssertEqual(schedule.day(forKey: "2027-02-19")?.hours, 2)
        for date in ["2027-01-15", "2027-01-29", "2027-02-19"] {
            XCTAssertEqual(schedule.day(forKey: date)?.hours, 2, date)
        }
        for date in ["2027-01-08", "2027-01-19", "2027-01-22", "2027-01-25", "2027-02-11", "2027-02-12"] {
            let day = try XCTUnwrap(schedule.day(forKey: date))
            XCTAssertEqual(day.hours, 10, date)
            XCTAssertTrue(day.note?.hasPrefix("Day off work") == true, date)
        }

        var long = 0
        for day in rebuilt where day.hours == 10 {
            long += 1
            XCTAssertFalse(day.hasCommute, day.date)
            if day.date <= "2027-01-03" {
                XCTAssertEqual(day.blocks.first?.start, "06:00", day.date)
            }
            for block in day.blocks {
                let parts = block.start.split(separator: ":").compactMap { Int($0) }
                let start = parts[0] * 60 + parts[1]
                XCTAssertFalse(start < 12 * 60 && start + block.minutes > 12 * 60,
                               "\(day.date) \(block.label) runs through lunch")
                XCTAssertLessThanOrEqual(start + block.minutes, 17 * 60, "\(day.date) \(block.label)")
            }
        }
        // 12 weekend days, 18 January, 15 February and the six days off work.
        // 31 December (off at short notice) is 9.25 h of one-hour sittings
        // with three 15-minute breaks.
        XCTAssertEqual(long, 20)
        XCTAssertEqual(schedule.day(forKey: "2026-12-31")?.hours ?? 0, 9.25, accuracy: 0.001)
        // 29 December he was off from 3 PM, and 30 December all day (7.5 h).
        XCTAssertEqual(schedule.day(forKey: "2026-12-29")?.hours, 5.5)
        XCTAssertEqual(schedule.day(forKey: "2026-12-30")?.hours, 7.5)
        XCTAssertFalse(try XCTUnwrap(schedule.day(forKey: "2026-12-30")).hasCommute)
        let workdays = rebuilt.filter { $0.hasCommute && $0.date != "2026-12-29" }
        XCTAssertEqual(workdays.count, 5)
        XCTAssertTrue(workdays.allSatisfy { abs($0.hours - 2) < 0.001 })

        let desk = rebuilt.reduce(0.0) { $0 + $1.deskHours }
        let travel = rebuilt.reduce(0) { $0 + $1.commuteMinutes }
        XCTAssertEqual(desk, 100.75, accuracy: 0.01)
        XCTAssertEqual(travel, 11 * 30)
    }

    /// 30 December 2026 (Brandon): plan the last stretch one week at a time.
    /// After Sun 3 January only the fixed dates keep blocks: the six papers
    /// and their reviews. Every other study day keeps its hours, says it is
    /// not planned yet, and each Sunday plans the next week. Dec 31 is nine
    /// one-hour written cases in the app, then marking; Jan 3 ends with the
    /// first planning hour.
    func testFromJanuary4ThePlanIsSetOneWeekAtATime() throws {
        for day in schedule.days where day.date > "2027-01-03" && day.date < "2027-02-20" {
            for block in day.blocks {
                XCTAssertTrue(block.kind == .mock || (block.kind == .review && block.label.contains("Practice Exam")),
                              "\(day.date) \(block.label) is planned ahead of its week")
            }
            if day.blocks.isEmpty && day.hours > 0 {
                XCTAssertTrue(day.note?.contains("Not planned yet") == true, day.date)
            }
            if day.hours > 0, let date = ScheduleDates.parse(day.date),
               Calendar(identifier: .gregorian).component(.weekday, from: date) == 1 {
                XCTAssertTrue(day.note?.contains("plan Monday to Sunday") == true, "\(day.date) is a Sunday")
            }
        }
        let open = rebuilt.filter { $0.date > "2027-01-03" && $0.blocks.isEmpty && $0.hours > 0 }
        XCTAssertEqual(open.count, 38)

        // 31 December (30 December, evening): no topic over an hour. Nine
        // cases' written questions in the app, all topics, then marking.
        let eve = try XCTUnwrap(schedule.day(forKey: "2026-12-31"))
        let sittings = eve.blocks.dropLast()
        XCTAssertEqual(sittings.count, 9)
        XCTAssertTrue(eve.blocks.allSatisfy { $0.minutes <= 60 }, "a block over an hour on 31 December")
        XCTAssertTrue(sittings.allSatisfy { $0.essaysOnly == true && $0.questionSource == .app && $0.caseID != nil })
        XCTAssertEqual(Set(sittings.compactMap(\.readingID)).count, 9, "nine topics")
        XCTAssertEqual(eve.blocks.last?.kind, .review)
        let sunday = try XCTUnwrap(schedule.day(forKey: "2027-01-03"))
        XCTAssertEqual(sunday.blocks.last?.start, "16:00")
        XCTAssertTrue(sunday.blocks.last?.label.hasPrefix("PLAN:") == true)
    }

    /// Written work first through 3 January, and the review hours name
    /// what to rework. From 4 January the rest is in calendar/backlog.md,
    /// sized with marking time, and each week is planned from it.
    func testWrittenWorkComesFirstAndEveryBankGetsItsHours() throws {
        var hours: [ScheduleBlockSource: Double] = [:]
        var sessions = 0
        for day in rebuilt {
            for block in day.blocks where block.kind == .questions {
                XCTAssertFalse(block.isCommute, "\(day.date) \(block.label)")
                let source = try XCTUnwrap(block.questionSource)
                hours[source, default: 0] += Double(block.minutes) / 60
                if source == .app {
                    XCTAssertNotNil(block.caseID, "\(day.date) \(block.label): app time is case writing")
                    sessions += 1
                }
            }
        }
        XCTAssertEqual(sessions, 15)
        XCTAssertEqual(hours[.app] ?? 0, 17, accuracy: 0.01)
        XCTAssertEqual(hours[.cfai] ?? 0, 3, accuracy: 0.01)
        XCTAssertEqual(hours[.eoc] ?? 0, 3, accuracy: 0.01)
        XCTAssertEqual(hours[.mm] ?? 0, 3, accuracy: 0.01)
        XCTAssertGreaterThan(hours[.app] ?? 0, hours[.cfai] ?? 0, "written work leads")

        // The review hours name what to rework, and ask the one question of
        // every miss: was it knowledge, or the way the question was asked?
        let fixes = rebuilt.flatMap(\.blocks).filter { $0.label.hasPrefix("FIX:") }
        XCTAssertEqual(fixes.count, 4)
        for block in fixes {
            XCTAssertEqual(block.kind, .review, block.label)
            XCTAssertNotNil(block.readingID, block.label)
            XCTAssertFalse(block.isCommute, block.label)
        }
        XCTAssertTrue(fixes.contains { $0.label.contains("Brinson-Fachler") })
        XCTAssertTrue(fixes.contains { $0.label.contains("Modified Dietz") })
        XCTAssertTrue(fixes.contains { $0.label.contains("immunization") })
        XCTAssertTrue(fixes.contains { $0.label.contains("Singer-Terhaar") })
    }
}
