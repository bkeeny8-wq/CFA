import Foundation
import SwiftData

/// What an import did, for the line Settings shows and for the sync log.
struct ProgressImportSummary: Equatable {
    var inserted = 0
    var updated = 0
    var skipped = 0

    var isEmpty: Bool { inserted == 0 && updated == 0 }

    var description: String {
        "Imported: \(inserted) new, \(updated) updated, \(skipped) skipped"
    }
}

/// Applies an `ExportPayload` to the store.
///
/// Lifted out of `SettingsView` so it can run from somewhere other than a
/// settings screen -- `ProgressSync` applies another device's file at launch,
/// and a 230-line merge living inside a `View` could not be called from there
/// or tested on its own.
///
/// The merge rules are unchanged from the manual import they came from, which
/// is the point: Settings promises "newer data wins, nothing is deleted", and
/// `ProgressMerge` exists because an earlier version broke that promise by
/// treating two nil dates as a win and silently clearing review flags.
enum ProgressImporter {

    @MainActor
    static func apply(
        _ payload: ExportPayload,
        context: ModelContext,
        content: ContentLoader,
        attempts: [Attempt],
        cards: [ReviewCard],
        sessions: [Session],
        losStudyStatuses: [LOSStudyStatus],
        dayCompletions: [DayCompletion],
        flashcardProgress: [FlashcardProgress],
        blockResults: [ScheduleBlockResult]
    ) throws -> ProgressImportSummary {
        var summary = ProgressImportSummary()

        let existingAttempts = Dictionary(
            attempts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for item in payload.attempts {
            if let existing = existingAttempts[item.id] {
                // An attempt is otherwise immutable once written, with one
                // exception: "why did I miss this?" can be asked after the
                // attempt has already synced, which adds a category and
                // appends to the feedback. Without this the other device
                // keeps the bare attempt forever and its error breakdown
                // undercounts. The incoming feedback is taken whole because a
                // diagnosis only ever appends to what was there.
                if existing.errorType == nil, let incoming = item.errorType {
                    existing.errorType = incoming
                    if let feedback = item.claudeFeedback, !feedback.isEmpty {
                        existing.claudeFeedback = feedback
                    }
                    summary.updated += 1
                } else {
                    summary.skipped += 1
                }
                continue
            }
            context.insert(Attempt(
                id: item.id,
                questionId: item.questionId,
                caseId: item.caseId,
                topicId: item.topicId,
                timestamp: item.timestamp,
                durationSeconds: item.durationSeconds,
                selectedOption: item.selectedOption,
                wasCorrect: item.wasCorrect,
                essayText: item.essayText,
                grade: item.grade,
                claudeFeedback: item.claudeFeedback,
                reasoningText: item.reasoningText,
                quality: item.quality,
                pointsEarned: item.pointsEarned,
                pointsPossible: item.pointsPossible,
                errorType: item.errorType
            ))
            summary.inserted += 1
        }

        let cardsByQuestion = Dictionary(uniqueKeysWithValues: cards.map { ($0.questionId, $0) })
        for item in payload.reviewCards {
            if let local = cardsByQuestion[item.questionId] {
                if ProgressMerge.importWins(
                    imported: item.lastAttemptedAt,
                    local: local.lastAttemptedAt
                ) {
                    local.easeFactor = item.easeFactor
                    local.interval = item.interval
                    local.repetitions = item.repetitions
                    local.dueDate = item.dueDate
                    local.totalAttempts = item.totalAttempts
                    local.totalCorrect = item.totalCorrect
                    local.lastAttemptedAt = item.lastAttemptedAt
                    local.flaggedForReview = item.flaggedForReview
                    summary.updated += 1
                } else {
                    summary.skipped += 1
                }
            } else {
                let meta = cardMetadata(for: item, content: content)
                let card = ReviewCard(
                    questionId: item.questionId,
                    caseId: meta.caseId,
                    topicId: meta.topicId,
                    readingIds: meta.readingIds,
                    losIds: meta.losIds
                )
                card.easeFactor = item.easeFactor
                card.interval = item.interval
                card.repetitions = item.repetitions
                card.dueDate = item.dueDate
                card.totalAttempts = item.totalAttempts
                card.totalCorrect = item.totalCorrect
                card.lastAttemptedAt = item.lastAttemptedAt
                card.flaggedForReview = item.flaggedForReview
                context.insert(card)
                summary.inserted += 1
            }
        }

        // Same newer-wins merge as review cards. Absent in backups written
        // before flashcards shipped, which is why the field is optional.
        let progressByCard = Dictionary(
            flashcardProgress.map { ($0.cardId, $0) }, uniquingKeysWith: { a, _ in a }
        )
        for item in payload.flashcardProgress ?? [] {
            guard let card = content.flashcard(id: item.cardId) else {
                summary.skipped += 1
                continue
            }
            let local = progressByCard[item.cardId] ?? {
                let row = FlashcardProgress(
                    cardId: item.cardId,
                    readingId: item.readingId ?? card.readingID,
                    areaId: item.areaId ?? card.areaID
                )
                context.insert(row)
                summary.inserted += 1
                return row
            }()
            guard ProgressMerge.importWins(
                imported: item.lastAttemptedAt,
                local: local.lastAttemptedAt
            ) else {
                summary.skipped += 1
                continue
            }
            local.easeFactor = item.easeFactor
            local.interval = item.interval
            local.repetitions = item.repetitions
            local.dueDate = item.dueDate
            local.totalAttempts = item.totalAttempts
            local.totalCorrect = item.totalCorrect
            local.lastAttemptedAt = item.lastAttemptedAt
            local.firstAttemptedAt = item.firstAttemptedAt
            local.flaggedForReview = item.flaggedForReview
            summary.updated += 1
        }

        let existingSessionIDs = Set(sessions.map(\.id))
        for item in payload.sessions {
            if existingSessionIDs.contains(item.id) {
                summary.skipped += 1
                continue
            }
            context.insert(Session(
                id: item.id,
                startedAt: item.startedAt,
                endedAt: item.endedAt,
                mode: item.mode,
                filterDescription: item.filterDescription,
                attemptIds: item.attemptIds
            ))
            summary.inserted += 1
        }

        let statusesByLOS = Dictionary(uniqueKeysWithValues: losStudyStatuses.map { ($0.losId, $0) })
        for item in payload.losStudyStatuses {
            if let local = statusesByLOS[item.losId] {
                if item.updatedAt >= local.updatedAt {
                    local.readingId = item.readingId
                    local.areaId = item.areaId
                    local.state = item.state
                    local.notes = item.notes
                    local.updatedAt = item.updatedAt
                    summary.updated += 1
                } else {
                    summary.skipped += 1
                }
            } else {
                context.insert(LOSStudyStatus(
                    losId: item.losId,
                    readingId: item.readingId,
                    areaId: item.areaId,
                    state: LOSStudyState(rawValue: item.state) ?? .notStarted,
                    notes: item.notes,
                    updatedAt: item.updatedAt
                ))
                summary.inserted += 1
            }
        }

        // Preserved exactly as it was in SettingsView, mid-run and all.
        //
        // Worth knowing rather than quietly moving: a save here commits
        // everything above it, so a throw in the two sections below leaves
        // this part on disk and the caller's `rollback()` only undoes the
        // rest. That is a pre-existing wrinkle, not something introduced by
        // lifting the code out, and changing it during an extraction is how
        // an extraction turns into a bug.
        try context.save()

        // Day completions (plan check-offs): upsert by dateKey.
        if let items = payload.dayCompletions {
            let existing = Dictionary(uniqueKeysWithValues:
                dayCompletions.map { ($0.dateKey, $0) })
            for item in items {
                if let row = existing[item.dateKey] {
                    if row.completedHours != item.completedHours {
                        row.completedHours = item.completedHours
                        summary.updated += 1
                    } else { summary.skipped += 1 }
                } else {
                    context.insert(DayCompletion(
                        dateKey: item.dateKey,
                        completedHours: item.completedHours))
                    summary.inserted += 1
                }
            }
        }

        // Recorded sittings: upsert by the block's result key. Newer-wins
        // on recordedAt like the card arms, because the same block can be
        // re-recorded on either device after a correction.
        if let items = payload.blockResults {
            let existing = Dictionary(
                blockResults.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }
            )
            for item in items {
                guard let row = existing[item.key] else {
                    context.insert(ScheduleBlockResult(
                        key: item.key,
                        dateKey: item.dateKey,
                        blockStart: item.blockStart,
                        blockLabel: item.blockLabel,
                        readingID: item.readingID,
                        source: item.source,
                        questionsAttempted: item.questionsAttempted,
                        questionsCorrect: item.questionsCorrect,
                        pointsEarned: item.pointsEarned,
                        pointsPossible: item.pointsPossible,
                        ranOutOfTime: item.ranOutOfTime,
                        confidence: item.confidence,
                        recordedAt: item.recordedAt))
                    summary.inserted += 1
                    continue
                }
                guard ProgressMerge.importWins(
                    imported: item.recordedAt, local: row.recordedAt
                ) else {
                    summary.skipped += 1
                    continue
                }
                row.blockLabel = item.blockLabel
                row.readingID = item.readingID
                row.source = item.source
                row.questionsAttempted = item.questionsAttempted
                row.questionsCorrect = item.questionsCorrect
                row.pointsEarned = item.pointsEarned
                row.pointsPossible = item.pointsPossible
                row.ranOutOfTime = item.ranOutOfTime
                row.confidence = item.confidence
                row.recordedAt = item.recordedAt
                summary.updated += 1
            }
        }

        return summary
    }

    /// Where a review card's case, topic, reading and LOS come from when the
    /// backup does not carry them: the live content, then the drill content,
    /// then a last-resort placeholder so an old backup still imports.
    static func cardMetadata(
        for item: ReviewCardExport,
        content: ContentLoader
    ) -> (caseId: String, topicId: String, readingIds: [String], losIds: [String]) {
        if let caseId = item.caseId, let topicId = item.topicId {
            return (caseId, topicId, item.readingIds ?? [], item.losIds ?? [])
        }
        if let q = content.question(id: item.questionId),
           let ctx = content.context(for: item.questionId) {
            return (ctx.caseId, ctx.topicId, q.primaryReadingIDs, q.candidateLOS)
        }
        if let drill = content.drillQuestion(id: item.questionId) {
            return (
                DrillAttemptContext.caseId(readingID: drill.readingID),
                drill.areaID,
                [drill.readingID],
                [drill.primaryLOS]
            )
        }
        return (
            item.caseId ?? "imported",
            item.topicId ?? "imported",
            item.readingIds ?? [],
            item.losIds ?? []
        )
    }
}
