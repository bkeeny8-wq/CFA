import Foundation
import SwiftData

@Model
final class Attempt {
    @Attribute(.unique) var id: UUID
    var questionId: String
    var caseId: String
    var topicId: String
    var timestamp: Date
    var durationSeconds: Int

    var selectedOption: String?
    var wasCorrect: Bool?

    var essayText: String?
    var grade: Int?
    var claudeFeedback: String?
    var reasoningText: String?

    var quality: Int?
    var pointsEarned: Int?
    var pointsPossible: Int?

    /// `GradingErrorType.rawValue` for why points were lost, when a grader
    /// said. A raw string rather than the enum so a category added later, or
    /// one a newer build wrote and this one does not know, survives a sync
    /// round trip instead of failing to decode.
    ///
    /// Optional with no default in the schema, which is what lets SwiftData
    /// add the column to an existing store without a migration plan.
    var errorType: String?

    init(
        id: UUID = UUID(),
        questionId: String,
        caseId: String,
        topicId: String,
        timestamp: Date = .now,
        durationSeconds: Int,
        selectedOption: String? = nil,
        wasCorrect: Bool? = nil,
        essayText: String? = nil,
        grade: Int? = nil,
        claudeFeedback: String? = nil,
        reasoningText: String? = nil,
        quality: Int? = nil,
        pointsEarned: Int? = nil,
        pointsPossible: Int? = nil,
        errorType: String? = nil
    ) {
        self.id = id
        self.questionId = questionId
        self.caseId = caseId
        self.topicId = topicId
        self.timestamp = timestamp
        self.durationSeconds = durationSeconds
        self.selectedOption = selectedOption
        self.wasCorrect = wasCorrect
        self.essayText = essayText
        self.grade = grade
        self.claudeFeedback = claudeFeedback
        self.reasoningText = reasoningText
        self.quality = quality
        self.pointsEarned = pointsEarned
        self.pointsPossible = pointsPossible
        self.errorType = errorType
    }
}
