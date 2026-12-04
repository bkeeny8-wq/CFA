import Foundation

enum ReadingStudyState {
    case done
    case inProgress
    case notStarted
}

enum StudyDisplay {
    struct NextLOS {
        let readingNumber: Int
        let readingShortTitle: String
        let losLetter: String
    }

    static func nextLOS(
        master: LOSMaster,
        statuses: [LOSStudyStatus],
        content: ContentLoader
    ) -> NextLOS? {
        let byLOS = Dictionary(uniqueKeysWithValues: statuses.map { ($0.losId, $0) })

        for area in master.areas {
            for reading in area.readings {
                for los in reading.los {
                    if byLOS[los.id]?.studyState != .mastered {
                        return NextLOS(
                            readingNumber: readingNumber(reading, content: content),
                            readingShortTitle: readingShortTitle(reading, content: content),
                            losLetter: los.letter
                        )
                    }
                }
            }
        }
        return nil
    }

    static func readingNumber(_ reading: Reading, content: ContentLoader) -> Int {
        content.readingNotes(id: reading.id)?.readingNumber ?? 0
    }

    static func readingShortTitle(_ reading: Reading, content: ContentLoader) -> String {
        if let title = content.readingNotes(id: reading.id)?.title, !title.isEmpty {
            return title
        }
        return Formatting.shortTopicName(reading.name)
    }

    static func readingState(
        reading: Reading,
        statuses: [LOSStudyStatus],
        attempts: [Attempt],
        content: ContentLoader
    ) -> ReadingStudyState {
        let progress = StudyPlannerStats.readingProgress(reading: reading, statuses: statuses)
        if progress.total > 0, progress.mastered == progress.total {
            return .done
        }

        let byLOS = Dictionary(uniqueKeysWithValues: statuses.map { ($0.losId, $0) })
        let hasStatus = reading.los.contains { byLOS[$0.id] != nil }
        let drillIDs = drillQuestionIDs(for: reading, content: content)
        let hasDrillAttempt = attempts.contains { drillIDs.contains($0.questionId) }

        if hasStatus || hasDrillAttempt {
            return .inProgress
        }
        return .notStarted
    }

    static func firstInProgressReadingID(
        in area: CurriculumArea,
        statuses: [LOSStudyStatus],
        attempts: [Attempt],
        content: ContentLoader
    ) -> String? {
        for reading in area.readings {
            if readingState(reading: reading, statuses: statuses, attempts: attempts, content: content) == .inProgress {
                return reading.id
            }
        }
        return nil
    }

    static func drillQuestionIDs(for reading: Reading, content: ContentLoader) -> Set<String> {
        guard let bundle = content.drillBundle(forReading: reading.id) else { return [] }
        return Set(bundle.drills.flatMap { $0.questions.map(\.id) })
    }

    static func drillCount(for reading: Reading, content: ContentLoader) -> Int {
        content.drillBundle(forReading: reading.id)?.totalQuestions ?? 0
    }

    static func drillAccuracy(
        reading: Reading,
        attempts: [Attempt],
        content: ContentLoader
    ) -> Double? {
        let ids = drillQuestionIDs(for: reading, content: content)
        guard !ids.isEmpty else { return nil }
        let relevant = attempts.filter { ids.contains($0.questionId) }
        let gradable = relevant.filter { $0.wasCorrect != nil }
        guard !gradable.isEmpty else { return nil }
        return Double(gradable.filter { $0.wasCorrect == true }.count) / Double(gradable.count)
    }

    /// Only questions the user has actually answered can be "due" — every
    /// card is seeded with `dueDate = .now`, so without the attempts test this
    /// pill reported the reading's entire question count on a fresh install.
    ///
    /// Uses `totalAttempts` alone rather than ReviewQueue's stricter union,
    /// because this call site has no attempts array in scope. The difference
    /// only shows for a question abandoned at the grading screen, which reads
    /// as not-started on this one pill.
    static func dueCount(for reading: Reading, cards: [ReviewCard], now: Date = .now) -> Int {
        cards.filter { card in
            card.totalAttempts > 0 && card.dueDate <= now && card.readingIds.contains(reading.id)
        }.count
    }

    /// Plan JSON still carries MM codes (`D3: B1-M1 …`). Today and Plan show
    /// the reading name; the code is a production leftover, not a study label.
    ///
    /// A question block reads "Source - Book # - Reading":
    /// "CFA App - Book 1 - CME pt 1". Everything else keeps the reading name.
    static func scheduleBlockTitle(_ block: ScheduleBlock, content: ContentLoader) -> String {
        if let title = questionBlockTitle(block, content: content) {
            return title
        }
        if let id = block.readingID, let match = content.reading(id: id) {
            return readingShortTitle(match.reading, content: content)
        }
        return stripPlanCode(block.label)
    }

    /// What Today calls a block in one word.
    ///
    /// Commute is tested first and wins over `kind`, which every leg sets to
    /// `questions`. The distinction the reader needs at 06:50 is not what sort
    /// of content it is — the whole plan is questions now — it is whether this
    /// one happens at the desk or on the train with no calculator.
    static func scheduleKindLabel(_ block: ScheduleBlock) -> String {
        if block.isCommute { return commuteLegLabel(block) }
        switch block.kind {
        case .questions: return "Drills"
        // `.mock` used to fall through to the keyword guesswork below and come
        // back "Notes", and `.review` was labelled "Case". Harmless while
        // every mock block sat alone on its day; 29 November stacks six of
        // them, and six rows reading "Notes" over a full practice sitting is
        // the kind of thing you plan a morning around.
        case .mock: return "Mock"
        case .review: return "Review"
        case .listen: return "Audio"
        case .deep3, .study, .video: return "Notes"
        default:
            let lower = block.label.lowercased()
            if lower.contains("case") { return "Case" }
            if lower.contains("drill") || lower.contains("question") { return "Drills" }
            return "Notes"
        }
    }

    /// Which leg of the commute, read off the label the plan writes
    /// (`Commute out: …` / `Commute back: …`).
    ///
    /// Falls back to the bare word rather than guessing from the start time:
    /// the morning leg begins 15 minutes after that day's last desk block, so
    /// it is 07:15 on a 1h day and 12:15 on a 6h one. Time does not identify
    /// the direction; only the label does.
    private static func commuteLegLabel(_ block: ScheduleBlock) -> String {
        let lower = block.label.lowercased()
        if lower.contains("commute out") { return "Commute out" }
        if lower.contains("commute back") { return "Commute back" }
        return "Commute"
    }

    /// "CFA App - Book 1 - CME pt 1". Nil for anything that is not a question
    /// sitting with a known source (notes, mocks, reviews, audio).
    ///
    /// A bundled ethics block names both readings ("Standard I + Standard
    /// II"). A block with no reading is the weak-spot slot, which picks its
    /// reading on the day, so it says that instead of a book.
    static func questionBlockTitle(_ block: ScheduleBlock, content: ContentLoader) -> String? {
        guard block.kind == .questions, let source = block.questionSource?.titleName else {
            return nil
        }
        let readings = block.readingIDs
        guard !readings.isEmpty else {
            return "\(source) - Weakest reading"
        }
        let names = readings
            .map { readingTitleName($0, content: content) ?? stripPlanCode(block.label) }
            .joined(separator: " + ")
        guard let book = block.book else { return "\(source) - \(names)" }
        return "\(source) - Book \(book) - \(names)"
    }

    /// The short name a block title uses for a reading. Falls back to the
    /// reading's own short title for an id this table does not know.
    static func readingTitleName(_ readingID: String, content: ContentLoader) -> String? {
        if let short = readingTitleNames[readingID] { return short }
        return content.reading(id: readingID).map { readingShortTitle($0.reading, content: content) }
    }

    /// Short enough for one line on Today. Keyed by reading id, in curriculum
    /// order, Book 1 to Book 6.
    static let readingTitleNames: [String: String] = [
        // Book 1
        "capital_market_expectations_part_1_framework_and_macro_considerations": "CME pt 1",
        "capital_market_expectations_part_2_forecasting_asset_class_returns": "CME pt 2",
        "overview_of_asset_allocation": "Asset allocation overview",
        "principles_of_asset_allocation": "Principles of asset allocation",
        "asset_allocation_with_real_world_constraints": "Asset allocation with constraints",
        // Book 2
        "overview_of_equity_portfolio_management": "Equity PM overview",
        "overview_of_fixed_income_portfolio_management": "Fixed income PM overview",
        "asset_allocation_to_alternative_investments": "Alternative investments",
        "an_overview_of_private_wealth_management": "Private wealth",
        "portfolio_management_for_institutional_investors": "Institutional investors",
        "trading_costs_and_electronic_markets": "Trading costs",
        "case_study_in_portfolio_management_institutional_swf": "SWF case study",
        // Book 3
        "portfolio_performance_evaluation": "Performance evaluation",
        "investment_manager_selection": "Manager selection",
        "overview_of_the_global_investment_performance_standards": "GIPS",
        // Book 4
        "options_strategies": "Options strategies",
        "swaps_forwards_and_futures_strategies": "Swaps, forwards & futures",
        "currency_management_an_introduction": "Currency management",
        // Book 5
        "code_and_standards": "Code & Standards",
        "guidance_standard_i_professionalism": "Standard I",
        "guidance_standard_ii_integrity_capital_markets": "Standard II",
        "guidance_standard_iii_duties_to_clients": "Standard III",
        "guidance_standard_iv_duties_to_employers": "Standard IV",
        "guidance_standard_v_investment_analysis": "Standard V",
        "guidance_standard_vi_conflicts_of_interest": "Standard VI",
        "guidance_standard_vii_responsibilities": "Standard VII",
        "application_of_code_and_standards_l3": "Applying the Code & Standards",
        "asset_manager_code_of_professional_conduct": "Asset Manager Code",
        // Book 6
        "index_based_equity_strategies": "Index equity",
        "active_equity_investing_strategies": "Active equity strategies",
        "active_equity_investing_portfolio_construction": "Active equity construction",
        "liability_driven_and_index_based_strategies": "LDI & index fixed income",
        "yield_curve_strategies": "Yield curve strategies",
        "fixed_income_active_management_credit_strategies": "Credit strategies",
        "trade_strategy_and_execution": "Trade execution",
        "case_study_in_portfolio_management_institutional_endowment": "Endowment case study",
    ]

    static func stripPlanCode(_ label: String) -> String {
        let pattern = #"^(?:D\d+|MM Video|MM Q|MM):\s*(?:B\d+-M\d+\s+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return label }
        let range = NSRange(label.startIndex..., in: label)
        let stripped = regex.stringByReplacingMatches(in: label, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? label : stripped
    }
}

/// The Progress pace tile's caption and value.
///
/// These shipped contradicting each other: the caption was
/// `delta < -0.5 ? "On pace" : "On pace"` — both branches the same string, a
/// half-finished edit — while the value beside it read "−12h" and the tile
/// tinted copper on the very same condition. Someone twelve hours behind the
/// plan was told "On pace".
///
/// Kept out of the view so the three states can be tested. The 0.5h deadband
/// is deliberate: the plan is in hours and a few minutes either way is noise,
/// not a status change.
enum SchedulePace {
    static let deadbandHours = 0.5

    /// What the tile is reporting: the state, not the number.
    static func caption(_ delta: Double) -> String {
        if abs(delta) < deadbandHours { return "On pace" }
        return delta > 0 ? "Ahead" : "Behind"
    }

    /// The number under it. An em dash when on pace — repeating "On pace" as
    /// both caption and value is what the old pairing did in the other
    /// direction, and it reads as a glitch.
    static func value(_ delta: Double) -> String {
        if abs(delta) < deadbandHours { return "—" }
        let magnitude = Formatting.hours(abs(delta), precise: true)
        return delta > 0 ? "+\(magnitude)" : "−\(magnitude)"
    }

    static func isBehind(_ delta: Double) -> Bool { delta <= -deadbandHours }
}
