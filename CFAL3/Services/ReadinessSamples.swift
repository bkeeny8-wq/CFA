import Foundation

/// Turns stored rows into `ScoredSample`s for `ReadinessStats`.
///
/// Two rules keep the pooled numbers honest:
/// - App answers come only from `Attempt`. A recorded sitting whose source is
///   the app is skipped, because the same questions already wrote attempts.
/// - Each in-app question is credited to ONE reading, the first its LOS tags
///   point at. Crediting every tagged reading would count a case question two
///   or three times in a book's accuracy.
enum ReadinessSamples {
    /// questionID → reading, for every bank case question and drill.
    static func readingByQuestion(content: ContentLoader) -> [String: String] {
        var readingByLOS: [String: String] = [:]
        for area in content.losMaster?.areas ?? [] {
            for reading in area.readings {
                for los in reading.los {
                    readingByLOS[los.id] = reading.id
                }
            }
        }
        var map: [String: String] = [:]
        for bundle in content.losDrillBundles.values {
            for group in bundle.drills {
                for drill in group.questions {
                    map[drill.id] = drill.readingID
                }
            }
        }
        for topic in content.questionBank?.topics ?? [] {
            for caseStudy in topic.cases {
                for question in caseStudy.questions where map[question.id] == nil {
                    if let reading = question.candidateLOS.lazy.compactMap({ readingByLOS[$0] }).first {
                        map[question.id] = reading
                    }
                }
            }
        }
        return map
    }

    /// readingID → `los_master` area id.
    static func areaByReading(content: ContentLoader) -> [String: String] {
        var map: [String: String] = [:]
        for area in content.losMaster?.areas ?? [] {
            for reading in area.readings {
                map[reading.id] = area.id
            }
        }
        for (readingID, areas) in QuizAssembler.readingTopicIndex(content: content) where map[readingID] == nil {
            if let area = areas.sorted().first { map[readingID] = area }
        }
        return map
    }

    /// Every reading `los_master` lists.
    static func knownReadings(content: ContentLoader) -> Set<String> {
        Set((content.losMaster?.areas ?? []).flatMap(\.readings).map(\.id))
    }

    /// Attempts on questions the app still has. An answer to a question that
    /// has since been removed (the two institutional case studies' drills and
    /// cases) stays stored, so nothing is lost, but it no longer counts toward
    /// accuracy, the trend, pace or coverage.
    static func current(_ attempts: [Attempt], readingByQuestion: [String: String]) -> [Attempt] {
        attempts.filter { readingByQuestion[$0.questionId] != nil }
    }

    /// Recorded sittings on a reading the app still has. A sitting with no
    /// reading (a mock, a review) is kept; one on a removed reading is not.
    static func current(_ samples: [ScoredSample], knownReadings: Set<String>) -> [ScoredSample] {
        samples.filter { sample in
            guard let id = sample.readingID else { return true }
            return knownReadings.contains(id)
        }
    }

    /// One sample per attempt. With `latestOnly`, only the newest attempt at
    /// each question: what you can do now, not every try on the way there.
    static func fromAttempts(
        _ attempts: [Attempt],
        readingByQuestion: [String: String],
        latestOnly: Bool
    ) -> [ScoredSample] {
        var chosen = attempts
        if latestOnly {
            var latest: [String: Attempt] = [:]
            for attempt in attempts {
                if let seen = latest[attempt.questionId], seen.timestamp >= attempt.timestamp { continue }
                latest[attempt.questionId] = attempt
            }
            chosen = Array(latest.values)
        }
        return chosen.compactMap { attempt in
            let reading = readingByQuestion[attempt.questionId]
            if let correct = attempt.wasCorrect {
                return ScoredSample(
                    source: .app, readingID: reading, date: attempt.timestamp,
                    mcAttempted: 1, mcCorrect: correct ? 1 : 0,
                    pointsEarned: 0, pointsPossible: 0
                )
            }
            if let earned = attempt.pointsEarned, let possible = attempt.pointsPossible, possible > 0 {
                return ScoredSample(
                    source: .app, readingID: reading, date: attempt.timestamp,
                    mcAttempted: 0, mcCorrect: 0,
                    pointsEarned: earned, pointsPossible: possible
                )
            }
            return nil
        }
    }

    /// Recorded Meldrum, CFAI and EOC sittings.
    static func fromBlockResults(_ results: [ScheduleBlockResult]) -> [ScoredSample] {
        results.compactMap { row in
            guard row.hasScore,
                  let source = ReadinessStats.externalSource(raw: row.source, label: row.blockLabel)
            else { return nil }
            return ScoredSample(
                source: source,
                readingID: row.readingID,
                date: ReadinessStats.date(fromKey: row.dateKey) ?? row.recordedAt,
                mcAttempted: row.questionsAttempted,
                mcCorrect: min(row.questionsCorrect, row.questionsAttempted),
                pointsEarned: row.pointsEarned ?? 0,
                pointsPossible: row.pointsPossible ?? 0
            )
        }
    }
}
