import Foundation
import Observation
import SwiftData
import SwiftUI

@Observable
final class ContentLoader {
    private(set) var questionBank: QuestionBank?
    private(set) var losMaster: LOSMaster?
    private(set) var topicSummaries: [TopicSummary] = []
    private(set) var readingNotesBundle: ReadingNotesBundle?
    private(set) var contentTargets: ContentTargets?
    private(set) var losDrillBundles: [String: LOSDrillBundle] = [:]
    private(set) var flashcardBundle: FlashcardBundle?
    private(set) var schedule: StudySchedule?
    private(set) var mmReview: MMReviewBundle?
    private(set) var cycleMap: CycleMap?
    private(set) var playbook: InstrumentPlaybook?
    private(set) var externalBanks: ExternalBanks?
    private(set) var commandWordBundle: CommandWordBundle?
    private(set) var loadError: String?

    private var commandWordsByWord: [String: CommandWord] = [:]
    private var commandWordEssayIDs: [String: [String]] = [:]
    private var commandWordLOSEssayIDs: [String: [String]] = [:]

    private var flashcardsByID: [String: Flashcard] = [:]
    private var flashcardsByReading: [String: [Flashcard]] = [:]

    private var questionsByID: [String: Question] = [:]
    private var drillQuestionsByID: [String: DrillQuestion] = [:]
    private var casesByID: [String: CaseStudy] = [:]
    private var topicsByID: [String: BankTopic] = [:]
    private var losByID: [String: LOS] = [:]
    private var readingNotesByID: [String: ReadingNotesEntry] = [:]
    private var questionContext: [String: (caseId: String, topicId: String)] = [:]

    var isLoaded: Bool { questionBank != nil }

    var totalQuestions: Int { questionBank?.totalQuestions ?? 0 }
    var totalTopics: Int { questionBank?.topics.count ?? 0 }
    var totalReadingNotes: Int { readingNotesByID.count }
    var totalDrillQuestions: Int { drillQuestionsByID.count }

    /// Every question a session or a review card can draw from: the case bank
    /// plus the LOS drills. This is the universe `bootstrapReviewCards` spans
    /// and the one an Attempt's questionId comes from, so it — not the
    /// bank-only `totalQuestions` — is the denominator for "attempted".
    var totalBankAndDrillQuestions: Int { totalQuestions + totalDrillQuestions }

    /// Tests and anything that already owns the main actor keep the sync path.
    func load() {
        do {
            apply(try Self.decodeSnapshot())
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Decode the ~9 MB bundle off the main actor, then publish ON it.
    ///
    /// The hop back is explicit and load-bearing. `ContentLoader` carries no
    /// actor isolation, so this `async` method resumes on the cooperative
    /// pool, not on the main actor — which meant `apply` rebuilt all seven
    /// lookup dictionaries on a background thread while SwiftUI was reading
    /// them on the main one. `rebuildIndexes` empties each dictionary before
    /// refilling it, so a view reading `drillQuestionsByID` during that window
    /// saw a half-built table and crashed inside `Dictionary._Variant.lookup`
    /// with `doesNotRecognizeSelector`. Eleven crash reports over two days,
    /// all with the same stack: HomeView.body -> ReviewQueue.plan ->
    /// ContentLoader.drillQuestion(id:).
    ///
    /// Verified rather than assumed: logging `Thread.isMainThread` from
    /// `apply` printed NO before this change and YES after.
    func loadOffMainActor() async {
        do {
            let snapshot = try await Task.detached(priority: .userInitiated) {
                try ContentLoader.decodeSnapshot()
            }.value
            await MainActor.run {
                apply(snapshot)
                loadError = nil
            }
        } catch {
            let message = error.localizedDescription
            await MainActor.run { loadError = message }
        }
    }

    func bootstrapReviewCards(context: ModelContext) {
        guard let bank = questionBank else { return }

        let descriptor = FetchDescriptor<ReviewCard>()
        let existing = (try? context.fetch(descriptor)) ?? []
        let existingIDs = Set(existing.map(\.questionId))

        for topic in bank.topics {
            for caseStudy in topic.cases {
                for question in caseStudy.questions {
                    guard !existingIDs.contains(question.id) else { continue }
                    let card = ReviewCard(
                        questionId: question.id,
                        caseId: caseStudy.id,
                        topicId: topic.id,
                        readingIds: question.primaryReadingIDs,
                        losIds: question.candidateLOS
                    )
                    context.insert(card)
                }
            }
        }

        for drill in drillQuestionsByID.values {
            guard !existingIDs.contains(drill.id) else { continue }
            let card = ReviewCard(
                questionId: drill.id,
                caseId: DrillAttemptContext.caseId(readingID: drill.readingID),
                topicId: drill.areaID,
                readingIds: [drill.readingID],
                losIds: [drill.primaryLOS]
            )
            context.insert(card)
        }
        try? context.save()
    }

    // MARK: - Decode

    private struct ContentSnapshot {
        let bank: QuestionBank
        let los: LOSMaster
        let summaries: [TopicSummary]
        let notes: ReadingNotesBundle
        let targets: ContentTargets?
        let drillBundles: [String: LOSDrillBundle]
        let flashcardBundle: FlashcardBundle?
        let schedule: StudySchedule?
        let mmReview: MMReviewBundle?
        let commandWords: CommandWordBundle?
        let cycleMap: CycleMap?
        let playbook: InstrumentPlaybook?
        let externalBanks: ExternalBanks?
    }

    private static func decodeSnapshot() throws -> ContentSnapshot {
        let bank: QuestionBank = try decodeJSON("question_bank")
        let los: LOSMaster = try decodeJSON("los_master")
        let summaries: [TopicSummary] = try decodeJSON("topics")
        let notes: ReadingNotesBundle = try decodeJSON("reading_notes")
        let targets: ContentTargets? = try? decodeJSON("content_targets")
        let drillBundles = try decodeDrillBundles()
        let flashcardBundle: FlashcardBundle? = try? decodeJSON("flashcards")
        let schedule: StudySchedule? = try? decodeJSON("study_schedule")
        // Optional in the same sense as flashcards: the manifest is tracked,
        // but the PDFs it indexes are not, so a clone decodes this fine and
        // simply has nothing to open.
        let mmReview: MMReviewBundle? = try? decodeJSON("mm_review")
        // Optional like the others: a decode failure hides the Cycle Map
        // entry card rather than taking the whole content load down.
        let cycleMap: CycleMap? = try? decodeJSON("cycle_map")
        // Optional like the rest: a decode failure hides the playbook entry
        // card rather than taking the whole content load down.
        let playbook: InstrumentPlaybook? = try? decodeJSON("instrument_playbook")
        // Optional too: without it a plan block names its source and says no
        // more, which is what every block did before the file existed.
        let externalBanks: ExternalBanks? = try? decodeJSON("external_banks")
        #if DEBUG
        if cycleMap == nil {
            print("CFAL3: cycle_map.json failed to decode")
        }
        #endif
        // Optional so a malformed edit to the command-word content degrades to
        // an empty guide instead of failing the whole bundle, the way a bad
        // schedule does.
        let commandWords: CommandWordBundle? = try? decodeJSON("command_words")
        #if DEBUG
        if schedule == nil {
            print("CFAL3: study_schedule.json failed to decode")
        }
        if commandWords == nil {
            print("CFAL3: command_words.json failed to decode")
        }
        #endif
        return ContentSnapshot(
            bank: bank,
            los: los,
            summaries: summaries,
            notes: notes,
            targets: targets,
            drillBundles: drillBundles,
            flashcardBundle: flashcardBundle,
            schedule: schedule,
            mmReview: mmReview,
            commandWords: commandWords,
            cycleMap: cycleMap,
            playbook: playbook,
            externalBanks: externalBanks
        )
    }

    private static func decodeJSON<T: Decodable>(_ name: String) throws -> T {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else {
            throw ContentLoadError.missingFile(name)
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func decodeDrillBundles() throws -> [String: LOSDrillBundle] {
        var bundles: [String: LOSDrillBundle] = [:]
        guard let index: LOSDrillIndex = try? decodeJSON("los_drills_index") else { return [:] }
        for entry in index.bundles {
            let bundle: LOSDrillBundle = try decodeJSON(entry.filename)
            if let readingID = bundle.readingID {
                bundles[readingID] = bundle
            }
        }
        return bundles
    }

    private func apply(_ snapshot: ContentSnapshot) {
        // Everything below replaces the lookup dictionaries wholesale, and
        // every reader of them is a SwiftUI view on the main thread. Publishing
        // from anywhere else is the race that produced eleven launch crashes.
        assert(Thread.isMainThread, "ContentLoader.apply must publish on the main thread")
        questionBank = snapshot.bank
        losMaster = snapshot.los
        topicSummaries = snapshot.summaries
        readingNotesBundle = snapshot.notes
        contentTargets = snapshot.targets
        losDrillBundles = snapshot.drillBundles
        schedule = snapshot.schedule
        mmReview = snapshot.mmReview
        cycleMap = snapshot.cycleMap
        playbook = snapshot.playbook
        externalBanks = snapshot.externalBanks
        applyFlashcards(snapshot.flashcardBundle)
        applyCommandWords(snapshot.commandWords)
        rebuildIndexes(from: snapshot.bank, los: snapshot.los, notes: snapshot.notes)
    }

    /// Flashcards are optional content: a build without the bundle simply shows
    /// an empty Cards tab rather than failing the whole content load.
    private func applyFlashcards(_ bundle: FlashcardBundle?) {
        flashcardsByID = [:]
        flashcardsByReading = [:]
        flashcardBundle = bundle
        guard let bundle else { return }
        for card in bundle.cards {
            flashcardsByID[card.id] = card
            flashcardsByReading[card.readingID, default: []].append(card)
        }
    }

    private func applyCommandWords(_ bundle: CommandWordBundle?) {
        commandWordBundle = bundle
        commandWordsByWord = [:]
        guard let bundle else { return }
        for entry in bundle.words {
            commandWordsByWord[entry.word.lowercased()] = entry
        }
    }

    /// In bundle order, which the content file keeps sorted by how many LOS
    /// each verb leads.
    var allCommandWords: [CommandWord] { commandWordBundle?.words ?? [] }

    /// Looks up by the verb as a stem writes it, so callers can pass a word
    /// lifted straight out of question text.
    func commandWord(_ word: String) -> CommandWord? {
        commandWordsByWord[word.lowercased()]
    }

    /// Bank essays whose stem actually uses this verb, in sitting order.
    ///
    /// Empty is a real answer, not a lookup failure: five of the seventeen
    /// words appear in no essay stem at all, which is why the content file
    /// gives those words a closest-shaped example instead. Callers must say
    /// so rather than presenting the example as a genuine item for the word.
    func essays(forCommandWord word: String) -> [Question] {
        (commandWordEssayIDs[word.lowercased()] ?? []).compactMap { questionsByID[$0] }
    }

    /// Bank essays that test the LOS this verb LEADS, whichever command word
    /// their own stem happens to use.
    ///
    /// This is the practice hand-off that actually works, and it exists
    /// because matching on the stem does not. The outline commands with
    /// seventeen verbs; only thirteen of them ever command a bank essay stem,
    /// and the tail of those thirteen is thin — ANALYZE once (and not at all
    /// since its one stem left with the SWF case study on 8 December 2026),
    /// COMPARE and INTERPRET twice each, DESCRIBE three times — which is why a top-N
    /// frequency count makes it look like eight. So four verbs — demonstrate,
    /// distinguish, formulate, select — match no essay at all by stem, while
    /// the statements they lead are covered perfectly well by essays that ask
    /// about them using a different command. Routing through the LOS finds
    /// those: demonstrate goes from 0 essays to 17, formulate 0 to 11.
    ///
    /// It was five verbs and twelve until the item-set waves gave CONTRAST
    /// six stems of its own.
    ///
    /// Both hand-offs are kept. Stem matching practises the command FORMAT;
    /// this practises the MATERIAL. They are different exercises, so the page
    /// offers them separately rather than silently picking one.
    func essays(leadingLOSFor word: String) -> [Question] {
        (commandWordLOSEssayIDs[word.lowercased()] ?? []).compactMap { questionsByID[$0] }
    }

    var allFlashcards: [Flashcard] { flashcardBundle?.cards ?? [] }
    var totalFlashcards: Int { flashcardsByID.count }

    func flashcard(id: String) -> Flashcard? { flashcardsByID[id] }

    func flashcards(forReading readingID: String) -> [Flashcard] {
        flashcardsByReading[readingID] ?? []
    }

    func flashcards(forArea areaID: String) -> [Flashcard] {
        allFlashcards.filter { $0.areaID == areaID }
    }

    /// Insert a progress row for every card that does not have one yet, so a
    /// newly added deck shows up as due instead of invisible.
    func bootstrapFlashcardProgress(context: ModelContext) {
        let cards = allFlashcards
        guard !cards.isEmpty else { return }

        let existing = (try? context.fetch(FetchDescriptor<FlashcardProgress>())) ?? []
        let existingIDs = Set(existing.map(\.cardId))
        var inserted = false

        for card in cards where !existingIDs.contains(card.id) {
            context.insert(
                FlashcardProgress(cardId: card.id, readingId: card.readingID, areaId: card.areaID)
            )
            inserted = true
        }
        if inserted { try? context.save() }
    }

    func drillBundle(forReading readingID: String) -> LOSDrillBundle? {
        losDrillBundles[readingID]
    }

    func drillQuestion(id: String) -> DrillQuestion? {
        drillQuestionsByID[id]
    }

    func drills(forLOS losID: String) -> [DrillQuestion] {
        drillQuestionsByID.values.filter { $0.primaryLOS == losID }.sorted { $0.number < $1.number }
    }

    /// Bank essays tagged to this LOS. Empty when the bank has none — callers
    /// must not invent items to fill the gap.
    func essays(forLOS losID: String) -> [Question] {
        questionsByID.values
            .filter { $0.type == .essay && $0.candidateLOS.contains(losID) }
            .sorted {
                let a = questionContext[$0.id]?.caseId ?? ""
                let b = questionContext[$1.id]?.caseId ?? ""
                if a != b { return a < b }
                if $0.number != $1.number { return $0.number < $1.number }
                return $0.id < $1.id
            }
    }

    func question(id: String) -> Question? { questionsByID[id] }
    func caseStudy(id: String) -> CaseStudy? { casesByID[id] }
    func topic(id: String) -> BankTopic? { topicsByID[id] }
    func los(id: String) -> LOS? { losByID[id] }
    func readingNotes(id: String) -> ReadingNotesEntry? { readingNotesByID[id] }

    func reading(id: String?) -> (area: CurriculumArea, reading: Reading)? {
        guard let id, let master = losMaster else { return nil }
        for area in master.areas {
            if let reading = area.readings.first(where: { $0.id == id }) {
                return (area, reading)
            }
        }
        return nil
    }

    func context(for questionId: String) -> (caseId: String, topicId: String)? {
        questionContext[questionId]
    }

    func allQuestionIDs() -> [String] {
        Array(questionsByID.keys)
    }

    /// The item-set questions for a reading, in the order the bank holds
    /// them: case by case, question by question.
    ///
    /// For a reading with no drills. The two case-study readings are practical
    /// application and have none on purpose, so the vignette cases tagged to
    /// them are the practice. Order is kept rather than shuffled because an
    /// item set is read against one vignette, and a shuffle would send the
    /// candidate back and forth between scenarios.
    ///
    /// Empty when the reading is unknown or has no statements, rather than
    /// everything: `questions(matchingLOS:)` reads an empty set as "no
    /// filter", which is right for a scope picker and wrong for a lookup.
    func caseQuestionIDs(forReading readingID: String) -> [String] {
        let statements = Set(reading(id: readingID)?.reading.los.map(\.id) ?? [])
        guard !statements.isEmpty, let bank = questionBank else { return [] }
        return bank.topics
            .flatMap(\.cases)
            .flatMap(\.questions)
            .filter { !Set($0.candidateLOS).isDisjoint(with: statements) }
            .map(\.id)
    }

    func questions(matchingLOS losIDs: Set<String>) -> [String] {
        guard !losIDs.isEmpty else { return allQuestionIDs() }
        return questionsByID.values
            .filter { !Set($0.candidateLOS).isDisjoint(with: losIDs) }
            .map(\.id)
    }

    func cases(forTopic topicID: String, losFilter: Set<String> = []) -> [CaseStudy] {
        guard let topic = topicsByID[topicID] else { return [] }
        guard !losFilter.isEmpty else { return topic.cases }
        return topic.cases.filter { caseStudy in
            caseStudy.questions.contains { question in
                !Set(question.candidateLOS).isDisjoint(with: losFilter)
            }
        }
    }

    private func rebuildIndexes(from bank: QuestionBank, los: LOSMaster, notes: ReadingNotesBundle) {
        questionsByID = [:]
        casesByID = [:]
        topicsByID = [:]
        losByID = [:]
        readingNotesByID = [:]
        drillQuestionsByID = [:]
        questionContext = [:]

        for topic in bank.topics {
            topicsByID[topic.id] = topic
            for caseStudy in topic.cases {
                casesByID[caseStudy.id] = caseStudy
                for question in caseStudy.questions {
                    questionsByID[question.id] = question
                    questionContext[question.id] = (caseStudy.id, topic.id)
                }
            }
        }

        rebuildCommandWordEssays()

        for item in los.losFlat {
            losByID[item.id] = item
        }

        for entry in notes.readings {
            readingNotesByID[entry.readingID] = entry
        }

        for bundle in losDrillBundles.values {
            for group in bundle.drills {
                for question in group.questions {
                    drillQuestionsByID[question.id] = question
                }
            }
        }
    }

    /// Built once per load rather than scanned per body pass: the guide's page
    /// asks for this every time it redraws, and the alternative is walking 227
    /// essay stems on each one.
    ///
    /// Matching is whole-word and case-insensitive. The bank writes command
    /// words in capitals, but a substring match would count "calculating" as
    /// calculate and "distinguishing" as distinguish.
    private func rebuildCommandWordEssays() {
        commandWordEssayIDs = [:]
        let words = Set(commandWordsByWord.keys)
        guard !words.isEmpty else { return }

        for question in questionsByID.values where question.type == .essay {
            for token in Set(Self.lowercasedWords(in: question.stem)) where words.contains(token) {
                commandWordEssayIDs[token, default: []].append(question.id)
            }
        }
        for (word, ids) in commandWordEssayIDs {
            commandWordEssayIDs[word] = ids.sorted { sittingOrder($0, $1) }
        }

        rebuildCommandWordLOSEssays(words: words)
    }

    /// Indexes essays by the command words of the LOS they are TAGGED to,
    /// rather than the command word their own stem uses.
    ///
    /// Uses the same clause-initial rule as the LOS counts: a verb counts when
    /// it opens the statement, or opens a clause after a comma, semicolon,
    /// "and", "or" or "then". Half the outline's statements carry two verbs
    /// ("recommend and justify", "identify and contrast"), and both of them
    /// genuinely command part of the answer, so an essay on such a statement
    /// belongs to both words.
    private func rebuildCommandWordLOSEssays(words: Set<String>) {
        commandWordLOSEssayIDs = [:]
        guard let master = losMaster else { return }

        var verbsByLOS: [String: Set<String>] = [:]
        for los in master.areas.flatMap(\.readings).flatMap(\.los) {
            let verbs = Self.clauseInitialWords(in: los.text).intersection(words)
            if !verbs.isEmpty { verbsByLOS[los.id] = verbs }
        }

        for question in questionsByID.values where question.type == .essay {
            var matched: Set<String> = []
            for losID in question.candidateLOS {
                if let verbs = verbsByLOS[losID] { matched.formUnion(verbs) }
            }
            for verb in matched {
                commandWordLOSEssayIDs[verb, default: []].append(question.id)
            }
        }
        for (word, ids) in commandWordLOSEssayIDs {
            commandWordLOSEssayIDs[word] = ids.sorted { sittingOrder($0, $1) }
        }
    }

    /// The words that open a clause in `text`, lowercased.
    ///
    /// Mirrors `scripts/derive_command_word_counts.py`. Keeping the rule in
    /// one place matters: the LOS counts on every row and the practice
    /// hand-off under every worked example both depend on it, and if they
    /// drifted a page could claim a verb leads 17 statements while offering
    /// practice drawn from a different set.
    static func clauseInitialWords(in text: String) -> Set<String> {
        let breakWords: Set<String> = ["and", "or", "then"]
        var result: Set<String> = []
        var expectingClauseStart = true

        for raw in text.lowercased().split(separator: " ") {
            let endedClause = raw.hasSuffix(",") || raw.hasSuffix(";")
            let token = raw.filter { $0.isLetter || $0 == "-" }
            guard !token.isEmpty else { continue }
            if expectingClauseStart { result.insert(String(token)) }
            expectingClauseStart = endedClause || breakWords.contains(String(token))
        }
        return result
    }

    /// Same ordering as `essays(forLOS:)`, so a word's sitting reads case by
    /// case in question order instead of by hash order.
    private func sittingOrder(_ lhs: String, _ rhs: String) -> Bool {
        let lhsCase = questionContext[lhs]?.caseId ?? ""
        let rhsCase = questionContext[rhs]?.caseId ?? ""
        if lhsCase != rhsCase { return lhsCase < rhsCase }
        let lhsNumber = questionsByID[lhs]?.number ?? 0
        let rhsNumber = questionsByID[rhs]?.number ?? 0
        if lhsNumber != rhsNumber { return lhsNumber < rhsNumber }
        return lhs < rhs
    }

    private static func lowercasedWords(in text: String) -> [String] {
        text.lowercased().split { !$0.isLetter }.map(String.init)
    }

}

enum ContentLoadError: LocalizedError {
    case missingFile(String)

    var errorDescription: String? {
        switch self {
        case .missingFile(let name):
            return "Missing bundled file: \(name).json"
        }
    }
}

struct ContentStatsView: View {
    @Environment(ContentLoader.self) private var content

    var body: some View {
        List {
            if let error = content.loadError {
                Text("Load error: \(error)")
            } else {
                // The union, matching every other total in the app — this
                // screen was the last one still advertising the bank's 490.
                Text("\(content.totalBankAndDrillQuestions.formatted()) questions (\(content.totalQuestions.formatted()) case · \(content.totalDrillQuestions.formatted()) drill) · \(content.totalReadingNotes) study notes · \(content.totalFlashcards.formatted()) cards")
            }
        }
        .navigationTitle("Content Stats")
    }
}
