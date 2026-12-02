import Foundation

/// Why points were lost, as one category the grader commits to.
///
/// The feedback itself is prose and cannot be counted. This is the part that
/// can: stored on the attempt, it is what lets Progress say "most of your
/// calculation misses are the wrong input, not the formula" instead of
/// leaving that pattern buried across fifty separate critiques.
enum GradingErrorType: String, CaseIterable, Codable {
    case formulaRecall = "formula_recall"
    case wrongInput = "wrong_input"
    case arithmetic
    case signOrUnits = "sign_or_units"
    case concept
    case commandWord = "command_word"
    case incomplete
    case none

    var label: String {
        switch self {
        case .formulaRecall: return "Formula or framework recall"
        case .wrongInput: return "Wrong input from the case"
        case .arithmetic: return "Arithmetic slip"
        case .signOrUnits: return "Sign or units"
        case .concept: return "Concept misunderstood"
        case .commandWord: return "Answered a different command"
        case .incomplete: return "Incomplete answer"
        case .none: return "No error"
        }
    }

    /// Lenient on purpose. A model that writes "Wrong Input" or "sign-or-units"
    /// means the category it nearly spelled, and a value outside the set must
    /// cost the tag, not the whole grade — so anything unrecognised is nil
    /// rather than a decoding failure.
    static func parse(_ raw: String?) -> GradingErrorType? {
        guard let raw else { return nil }
        let key = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        return GradingErrorType(rawValue: key)
    }
}

struct GradingResult: Codable, Equatable {
    let grade: Int
    let verdict: String
    let strengths: [String]
    let gaps: [String]
    let corrections: [String]
    let modelAnswer: String
    let pointsEarned: Int?
    let pointsPossible: Int?
    let partBreakdown: [String]
    /// Nil when the grader gave no category or one outside the known set.
    let errorType: GradingErrorType?
    /// Where the points went, in a sentence or two. Empty at full credit.
    let errorDiagnosis: String
    /// Calculation items only: one line per step.
    let workedSolution: [String]

    enum CodingKeys: String, CodingKey {
        case grade, verdict, strengths, gaps, corrections
        case modelAnswer = "model_answer"
        case pointsEarned = "points_earned"
        case pointsPossible = "points_possible"
        case partBreakdown = "part_breakdown"
        case errorType = "error_type"
        case errorDiagnosis = "error_diagnosis"
        case workedSolution = "worked_solution"
    }

    init(
        grade: Int,
        verdict: String,
        strengths: [String],
        gaps: [String],
        corrections: [String],
        modelAnswer: String,
        pointsEarned: Int?,
        pointsPossible: Int?,
        partBreakdown: [String],
        errorType: GradingErrorType? = nil,
        errorDiagnosis: String = "",
        workedSolution: [String] = []
    ) {
        self.grade = grade
        self.verdict = verdict
        self.strengths = strengths
        self.gaps = gaps
        self.corrections = corrections
        self.modelAnswer = modelAnswer
        self.pointsEarned = pointsEarned
        self.pointsPossible = pointsPossible
        self.partBreakdown = partBreakdown
        self.errorType = errorType
        self.errorDiagnosis = errorDiagnosis
        self.workedSolution = workedSolution
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        grade = try c.decode(Int.self, forKey: .grade)
        verdict = try c.decode(String.self, forKey: .verdict)
        strengths = try c.decodeIfPresent([String].self, forKey: .strengths) ?? []
        gaps = try c.decodeIfPresent([String].self, forKey: .gaps) ?? []
        corrections = try c.decodeIfPresent([String].self, forKey: .corrections) ?? []
        modelAnswer = try c.decodeIfPresent(String.self, forKey: .modelAnswer) ?? ""
        pointsEarned = try c.decodeIfPresent(Int.self, forKey: .pointsEarned)
        pointsPossible = try c.decodeIfPresent(Int.self, forKey: .pointsPossible)
        partBreakdown = try c.decodeIfPresent([String].self, forKey: .partBreakdown) ?? []
        // Every new field is optional and tolerant: these arrive from a model,
        // and a missing or oddly typed extra must never fail a grade that is
        // otherwise complete.
        errorType = GradingErrorType.parse(try? c.decodeIfPresent(String.self, forKey: .errorType))
        errorDiagnosis = (try? c.decodeIfPresent(String.self, forKey: .errorDiagnosis)) ?? ""
        workedSolution = (try? c.decodeIfPresent([String].self, forKey: .workedSolution)) ?? []
    }

    /// "5/6 points" when points were graded, nil otherwise.
    var pointsSummary: String? {
        guard let pointsEarned, let pointsPossible, pointsPossible > 0 else { return nil }
        return "\(pointsEarned)/\(pointsPossible) points"
    }

    var feedbackMarkdown: String {
        var parts: [String] = []
        if let pointsSummary {
            parts.append("**\(pointsSummary)** — \(verdict)")
        } else {
            parts.append("**\(verdict)**")
        }
        if !partBreakdown.isEmpty {
            parts.append(
                "**Part scores**\n" + partBreakdown.map { "- \($0)" }.joined(separator: "\n")
            )
        }
        if !errorDiagnosis.isEmpty {
            parts.append("**What went wrong**\n\(errorDiagnosis)")
        }
        if !strengths.isEmpty {
            parts.append("**Strengths**\n" + strengths.map { "- \($0)" }.joined(separator: "\n"))
        }
        if !gaps.isEmpty {
            parts.append("**Gaps**\n" + gaps.map { "- \($0)" }.joined(separator: "\n"))
        }
        if !corrections.isEmpty {
            parts.append("**Corrections**\n" + corrections.map { "- \($0)" }.joined(separator: "\n"))
        }
        if !workedSolution.isEmpty {
            parts.append("**Worked solution**\n" + GradingResult.numbered(workedSolution))
        }
        if !modelAnswer.isEmpty {
            parts.append("**Model answer**\n\(modelAnswer)")
        }
        return parts.joined(separator: "\n\n")
    }

    /// "1. …" lines, whatever the model put in front of each step. Asked for
    /// bare steps it still sometimes writes "Step 2:" or "2)", and numbering
    /// those again gives "2. 2) …".
    ///
    /// The marker has to be followed by a space, and a hyphen does not count
    /// as one. These are arithmetic steps: "2.5% + 1.5% = 4.0%" and
    /// "3 - 1 = 2" both begin with a number, and a looser pattern ate the
    /// "2." and the "3 -" off the front of them.
    static func numbered(_ steps: [String]) -> String {
        steps.enumerated().map { index, raw in
            var step = raw.trimmingCharacters(in: .whitespaces)
            if let range = step.range(
                of: #"^(step\s*)?\d+\s*[.):]\s+"#,
                options: [.regularExpression, .caseInsensitive]
            ) {
                step.removeSubrange(range)
            }
            return "\(index + 1). \(step)"
        }.joined(separator: "\n")
    }
}

/// The answer to "why did I miss this?" on a multiple-choice question.
///
/// Separate from GradingResult because nothing is being graded: the answer is
/// already known to be wrong, and the only question is which mistake leads to
/// the option that was picked.
struct MissDiagnosis: Decodable, Equatable {
    let errorType: GradingErrorType?
    let diagnosis: String
    let trap: String
    let fix: String
    let workedSolution: [String]

    enum CodingKeys: String, CodingKey {
        case diagnosis, trap, fix
        case errorType = "error_type"
        case workedSolution = "worked_solution"
    }

    init(
        errorType: GradingErrorType?,
        diagnosis: String,
        trap: String = "",
        fix: String = "",
        workedSolution: [String] = []
    ) {
        self.errorType = errorType
        self.diagnosis = diagnosis
        self.trap = trap
        self.fix = fix
        self.workedSolution = workedSolution
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // The diagnosis is the one field that has to be there; a reply
        // without it has nothing to show.
        diagnosis = try c.decode(String.self, forKey: .diagnosis)
        errorType = GradingErrorType.parse(try? c.decodeIfPresent(String.self, forKey: .errorType))
        trap = (try? c.decodeIfPresent(String.self, forKey: .trap)) ?? ""
        fix = (try? c.decodeIfPresent(String.self, forKey: .fix)) ?? ""
        workedSolution = (try? c.decodeIfPresent([String].self, forKey: .workedSolution)) ?? []
    }

    var feedbackMarkdown: String {
        var parts = ["**Why you missed it**\n\(diagnosis)"]
        if !trap.isEmpty { parts.append("**What your option actually is**\n\(trap)") }
        if !workedSolution.isEmpty {
            parts.append("**Worked solution**\n" + GradingResult.numbered(workedSolution))
        }
        if !fix.isEmpty { parts.append("**Next time**\n\(fix)") }
        return parts.joined(separator: "\n\n")
    }
}

enum GradingResponseParser {
    /// LocalizedError, because these surface directly under the Submit button
    /// in QuestionAttemptView. Without it the user reads
    /// "The operation couldn't be completed. (CFAL3...ParserError error 1.)"
    enum ParserError: LocalizedError, Equatable {
        case empty
        case invalidJSON

        var errorDescription: String? {
            switch self {
            case .empty:
                return "The grader returned an empty response. Check your connection and submit again."
            case .invalidJSON:
                return "The grader's response couldn't be read. Submit again, or switch grader model in Settings."
            }
        }
    }

    static func parse(_ raw: String) throws -> GradingResult {
        try decode(GradingResult.self, from: raw)
    }

    static func parseDiagnosis(_ raw: String) throws -> MissDiagnosis {
        try decode(MissDiagnosis.self, from: raw)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from raw: String) throws -> T {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ParserError.empty }

        for candidate in candidateJSONStrings(from: trimmed) {
            if let data = candidate.data(using: .utf8),
               let result = try? JSONDecoder().decode(type, from: data) {
                return result
            }
        }
        throw ParserError.invalidJSON
    }

    static func candidateJSONStrings(from raw: String) -> [String] {
        var results: [String] = []
        let stripped = stripCodeFences(raw)
        results.append(stripped)

        if let object = extractFirstJSONObject(from: stripped) {
            results.append(object)
        }
        return Array(Set(results))
    }

    static func stripCodeFences(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("```") {
            value = value.replacingOccurrences(of: "```json", with: "")
            value = value.replacingOccurrences(of: "```", with: "")
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    static func extractFirstJSONObject(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        // Braces inside a JSON string are text, not structure. Counting them
        // was harmless while feedback was prose; a worked solution can quote
        // set notation or a formula, and one unbalanced "{" in a step cut the
        // object short and lost the whole grade.
        var inString = false
        var escaped = false
        for index in text[start...].indices {
            let char = text[index]
            if inString {
                if escaped { escaped = false }
                else if char == "\\" { escaped = true }
                else if char == "\"" { inString = false }
                continue
            }
            if char == "\"" { inString = true; continue }
            if char == "{" { depth += 1 }
            if char == "}" {
                depth -= 1
                if depth == 0 {
                    return String(text[start...index])
                }
            }
        }
        return nil
    }
}
