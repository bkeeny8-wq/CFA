import Foundation

/// How big the banks outside this app are, and how fast questions go.
///
/// The plan sends desk hours to three places, and for two of them it knew
/// nothing but the name. "CFAI Q: Options Strategies, 60m" does not say
/// whether that module holds four questions or forty, so an hour could be
/// planned against three questions and nobody would see it until the hour
/// came. These are the counts, read off the two dashboards, and the measured
/// pace on each bank, so a block can say what it actually is.
struct ExternalBanks: Codable {
    struct Pace: Codable {
        let appDrill: Int
        let meldrum: Int
        let cfaInstitute: Int
        /// Optional so a file written before the books were counted still
        /// decodes; a missing pace falls back to the CFA Institute one.
        let endOfChapter: Int?

        enum CodingKeys: String, CodingKey {
            case appDrill = "app_drill"
            case meldrum
            case cfaInstitute = "cfa_institute"
            case endOfChapter = "end_of_chapter"
        }
    }

    struct CFAInstitute: Codable {
        struct Extra: Codable {
            let name: String
            let areaID: String
            let questions: Int

            enum CodingKeys: String, CodingKey {
                case name, questions
                case areaID = "area_id"
            }
        }

        let total: Int
        let byReading: [String: Int]
        let extras: [Extra]

        enum CodingKeys: String, CodingKey {
            case total, extras
            case byReading = "by_reading"
        }
    }

    struct Meldrum: Codable {
        let total: Int
        let byBook: [String: Int]

        enum CodingKeys: String, CodingKey {
            case total
            case byBook = "by_book"
        }
    }

    /// The curriculum's own end-of-chapter practice problems, counted from
    /// the six volumes. Nil in a file that predates the count; nothing is
    /// shown for a source with no numbers behind it.
    struct EndOfChapter: Codable {
        let total: Int?
        let byReading: [String: Int]

        enum CodingKeys: String, CodingKey {
            case total
            case byReading = "by_reading"
        }
    }

    let asOf: String
    let paceSeconds: Pace
    let cfaInstitute: CFAInstitute
    let meldrum: Meldrum
    let endOfChapter: EndOfChapter?

    enum CodingKeys: String, CodingKey {
        case meldrum
        case asOf = "as_of"
        case paceSeconds = "pace_seconds"
        case cfaInstitute = "cfa_institute"
        case endOfChapter = "end_of_chapter"
    }
}

/// What a plan block is, in two short lines: where the questions are, and
/// how many of them the block is.
struct PlanExercise: Equatable {
    /// "This app · drills", "Mark Meldrum question bank", …
    let what: String
    /// "about 80 at 45 s each · 75 available, 61 unseen". Nil when there is
    /// nothing true to say.
    let howMuch: String?

    var line: String {
        howMuch.map { "\(what) · \($0)" } ?? what
    }

    // MARK: - Arithmetic

    /// How many questions fit in a block at a given pace.
    static func capacity(minutes: Int, secondsEach: Int) -> Int {
        guard minutes > 0, secondsEach > 0 else { return 0 }
        return minutes * 60 / secondsEach
    }

    /// Round to the nearest five once the number is big enough that the
    /// units digit is noise. "about 77" claims a precision a pace does not
    /// have; "about 75" does not.
    static func rounded(_ count: Int) -> Int {
        count < 20 ? count : Int((Double(count) / 5).rounded()) * 5
    }

    static func paceLabel(_ seconds: Int) -> String {
        seconds < 90 ? "\(seconds) s each" : "\(Int((Double(seconds) / 60).rounded())) min each"
    }

    /// "about 80 at 45 s each", or "all 12" when the block outlasts the pool.
    static func sitting(available: Int?, minutes: Int, secondsEach: Int) -> String {
        let fits = capacity(minutes: minutes, secondsEach: secondsEach)
        if let available, available <= fits {
            return available == 1 ? "the 1 question" : "all \(available)"
        }
        return "about \(rounded(fits)) at \(paceLabel(secondsEach))"
    }

    // MARK: - Describing a block

    /// Nil for blocks that are not a question sitting of some kind: practice
    /// exams, reviews, the book sweep. Their labels already say what they are.
    static func describe(
        _ block: ScheduleBlock,
        content: ContentLoader,
        attempted: Set<String>
    ) -> PlanExercise? {
        if block.kind == .listen {
            return PlanExercise(what: "Audio episode", howMuch: "\(block.minutes) min, nothing to answer")
        }
        guard block.kind == .questions, let source = block.questionSource else { return nil }
        let banks = content.externalBanks

        switch source {
        case .app:
            return describeApp(block, content: content, attempted: attempted,
                               pace: banks?.paceSeconds.appDrill ?? 45)
        case .mm:
            guard let banks else { return PlanExercise(what: "Mark Meldrum question bank", howMuch: nil) }
            var parts = [sitting(available: nil, minutes: block.minutes,
                                 secondsEach: banks.paceSeconds.meldrum)]
            if let book = block.book, let size = banks.meldrum.byBook[String(book)] {
                parts.append("Book \(book) holds \(size)")
            }
            return PlanExercise(what: "Mark Meldrum question bank",
                                howMuch: parts.joined(separator: " · "))
        case .cfai:
            return describeCFAInstitute(block, content: content, banks: banks)
        case .eoc:
            return describeEndOfChapter(block, banks: banks)
        case .other:
            return nil
        }
    }

    private static func describeApp(
        _ block: ScheduleBlock,
        content: ContentLoader,
        attempted: Set<String>,
        pace: Int
    ) -> PlanExercise {
        if let caseID = block.caseID, let study = content.caseStudy(id: caseID) {
            // A two-hour written session sits a second case after the first;
            // count both, or the line undersells the block by half.
            let studies = [study] + (block.alsoCaseIDs ?? []).compactMap { content.caseStudy(id: $0) }
            let questions = studies.flatMap(\.questions)
            let essays = questions.filter { $0.type == .essay }
            let choice = questions.count - essays.count
            let points = essays.compactMap(\.points).reduce(0, +)
            var parts = ["\(essays.count) \(essays.count == 1 ? "essay" : "essays")"]
            if block.essaysOnly == true {
                parts.append("written questions only")
            } else if choice > 0 {
                parts.append("\(choice) multiple choice")
            }
            var how = parts.joined(separator: ", ")
            if studies.count > 1 { how = "\(studies.count) cases: " + how }
            if points > 0 { how += " · \(points) points" }
            return PlanExercise(what: "This app · case", howMuch: how)
        }

        if let caseIDs = block.caseMCIDs, !caseIDs.isEmpty {
            let studies = caseIDs.compactMap { content.caseStudy(id: $0) }
            let choice = studies.reduce(0) { sum, study in sum + study.questions.filter { $0.type == .mc }.count }
            let cases = studies.count == 1 ? "1 case" : "\(studies.count) cases"
            return PlanExercise(what: "This app · case multiple choice",
                                howMuch: "\(choice) questions from \(cases), essays later")
        }

        guard let readingID = block.readingID else {
            return PlanExercise(
                what: "This app · drills on your weakest reading",
                howMuch: sitting(available: nil, minutes: block.minutes, secondsEach: pace)
            )
        }

        if let bundle = content.drillBundle(forReading: readingID) {
            let all = bundle.drills.flatMap(\.questions)
            // A commute leg can only serve what needs no calculator, so its
            // pool is the phone-friendly slice, not the reading's whole set.
            let pool = block.isCommute ? all.filter(\.isPhoneFriendly) : all
            let unseen = pool.filter { !attempted.contains($0.id) }.count
            var available = "\(pool.count) available"
            if !block.isCommute {
                let calculator = all.count - all.filter(\.isPhoneFriendly).count
                if calculator > 0 { available += " (\(calculator) need a calculator)" }
            }
            let how = [
                sitting(available: pool.count, minutes: block.minutes, secondsEach: pace),
                available + ", \(unseen) unseen",
            ].joined(separator: " · ")
            return PlanExercise(
                what: block.isCommute ? "This app · phone drills" : "This app · drills",
                howMuch: how
            )
        }

        let caseQuestions = content.caseQuestionIDs(forReading: readingID).count
        return PlanExercise(
            what: "This app · case questions",
            howMuch: caseQuestions > 0
                ? "\(caseQuestions) questions, this reading has no drills"
                : nil
        )
    }

    private static func describeCFAInstitute(
        _ block: ScheduleBlock,
        content: ContentLoader,
        banks: ExternalBanks?
    ) -> PlanExercise {
        let what = "CFA Institute · Learning Ecosystem"
        guard let banks else { return PlanExercise(what: what, howMuch: nil) }
        let pace = banks.paceSeconds.cfaInstitute

        guard let readingID = block.readingID,
              let inModule = banks.cfaInstitute.byReading[readingID] else {
            return PlanExercise(
                what: what,
                howMuch: sitting(available: nil, minutes: block.minutes, secondsEach: pace)
            )
        }

        var parts: [String]
        if inModule == 0 {
            parts = ["no questions in this module"]
        } else {
            parts = [
                sitting(available: inModule, minutes: block.minutes, secondsEach: pace),
                "\(inModule) in this module",
            ]
            if inModule <= capacity(minutes: block.minutes, secondsEach: pace) {
                parts = [parts[0] + " in this module"]
            }
        }

        // A thin module does not fill the hour. Say where the rest of it is
        // rather than leaving forty minutes unaccounted for.
        if inModule < capacity(minutes: block.minutes, secondsEach: pace),
           let areaID = content.reading(id: readingID)?.area.id {
            for extra in banks.cfaInstitute.extras where extra.areaID == areaID {
                parts.append("then \(extra.name) (\(extra.questions))")
            }
        }
        return PlanExercise(what: what, howMuch: parts.joined(separator: " · "))
    }

    private static func describeEndOfChapter(
        _ block: ScheduleBlock,
        banks: ExternalBanks?
    ) -> PlanExercise {
        let what = "CFA curriculum · end-of-chapter"
        guard let banks else { return PlanExercise(what: what, howMuch: nil) }
        let pace = banks.paceSeconds.endOfChapter ?? banks.paceSeconds.cfaInstitute

        guard let counts = banks.endOfChapter?.byReading,
              let readingID = block.readingID,
              let inModule = counts[readingID] else {
            return PlanExercise(
                what: what,
                howMuch: sitting(available: nil, minutes: block.minutes, secondsEach: pace)
            )
        }
        if inModule == 0 {
            return PlanExercise(what: what, howMuch: "no practice problems in this module")
        }
        if inModule <= capacity(minutes: block.minutes, secondsEach: pace) {
            return PlanExercise(
                what: what,
                howMuch: sitting(available: inModule, minutes: block.minutes, secondsEach: pace)
                    + " in this module"
            )
        }
        return PlanExercise(
            what: what,
            howMuch: [
                sitting(available: inModule, minutes: block.minutes, secondsEach: pace),
                "\(inModule) in this module",
            ].joined(separator: " · ")
        )
    }
}
