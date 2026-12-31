import SwiftUI
import SwiftData

struct GradingResultView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(StudySessionCoordinator.self) private var sessionCoordinator
    @Environment(ClaudeGrader.self) private var grader
    @Query private var cards: [ReviewCard]

    let attempt: Attempt
    let question: Question
    let caseStudy: CaseStudy?
    let standalone: Bool
    /// Opened from a finished sitting's debrief to look back at an answer.
    /// The answer was rated when it was submitted, so there is no rating row
    /// and no "Next": the sheet around it owns navigation.
    var reviewOnly: Bool = false

    @State private var selectedQuality: Int?
    @State private var showAllRationales = false
    @State private var showYourAnswer = false
    @State private var savedQuality = false
    @State private var showVignette = false
    @State private var isDiagnosing = false
    @State private var diagnosisError: String?
    @State private var diagnosisTask: Task<Void, Never>?

    private var reviewCard: ReviewCard? {
        cards.first { $0.questionId == attempt.questionId }
    }

    private var defaultQuality: Int {
        if let grade = attempt.grade {
            return ReviewScheduler.suggestedQuality(essayGrade: grade)
        }
        if let wasCorrect = attempt.wasCorrect {
            return ReviewScheduler.suggestedQuality(wasCorrect: wasCorrect)
        }
        return 3
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                verdictCard
                questionCard
                partScoresCard
                graderNotesCard
                missDiagnosisCard
                guidelineAnswerCard
                yourAnswerCard
                if !reviewOnly {
                    footerRow
                }
            }
            .padding()
            // The CONTENT is capped, not the scroll view. Capping the
            // ScrollView itself left the ~330pt either side of it outside the
            // scrollable area, so a flick started in the margin — most of the
            // screen on an iPad — did nothing at all.
            .readableContentWidth(700)
        }
        .frame(maxWidth: .infinity)
        .navigationTitle(reviewOnly ? "Review" : "Result")
        .navigationBarBackButtonHidden(!reviewOnly && !standalone && sessionCoordinator.isActive)
        .onAppear {
            selectedQuality = ReviewRating.nearest(defaultQuality).rawValue
            // Looking back at an answer is the point of the review screen.
            if reviewOnly { showYourAnswer = true }
        }
        .onDisappear {
            diagnosisTask?.cancel()
            diagnosisTask = nil
        }
    }

    /// A missed multiple-choice answer that has not been explained yet, on a
    /// build that can reach the grader.
    private var canDiagnoseMiss: Bool {
        question.type == .mc
            && attempt.wasCorrect == false
            && attempt.selectedOption != nil
            && question.correct != nil
            && attempt.errorType == nil
            && GraderConfig.isGraderConfigured
    }

    /// One tap, no typing. The canned rationale says why the keyed answer is
    /// right; this asks the different question of which mistake leads to the
    /// option that was actually picked, which is the one a candidate needs
    /// answered after a miss on a calculation.
    @ViewBuilder
    private var missDiagnosisCard: some View {
        if canDiagnoseMiss {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    startDiagnosis()
                } label: {
                    HStack(spacing: 8) {
                        if isDiagnosing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "questionmark.circle")
                        }
                        Text(isDiagnosing ? "Working out what went wrong…" : "Why did I miss this?")
                            .font(.body.weight(.medium))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
                .disabled(isDiagnosing)
                .accessibilityIdentifier("result.diagnoseMiss")

                if let diagnosisError {
                    Text(diagnosisError)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cfaCard()
        }
    }

    private func startDiagnosis() {
        guard !isDiagnosing,
              let chosen = attempt.selectedOption,
              let correct = question.correct else { return }
        isDiagnosing = true
        diagnosisError = nil

        diagnosisTask = Task { @MainActor in
            defer { isDiagnosing = false }
            do {
                let diagnosis = try await grader.diagnoseMiss(
                    vignette: caseStudy?.vignette ?? "",
                    stem: question.stem,
                    options: question.options ?? [:],
                    correctOption: correct,
                    correctRationale: question.rationales?[correct] ?? "",
                    chosenOption: chosen,
                    chosenRationale: question.rationales?[chosen] ?? "",
                    // Unclassified is treated as needing one, the same safe
                    // default the rest of the app uses.
                    needsCalculator: question.needsCalculator ?? true
                )
                guard !Task.isCancelled else { return }
                // Appended, never replacing: a reasoning critique written at
                // submit time is still worth having beside the diagnosis.
                let existing = attempt.claudeFeedback ?? ""
                attempt.claudeFeedback = existing.isEmpty
                    ? diagnosis.feedbackMarkdown
                    : existing + "\n\n" + diagnosis.feedbackMarkdown
                // An uncategorised diagnosis is still recorded as done, so the
                // button does not offer to spend tokens on the same question
                // twice; "concept" is the closest honest default for a miss.
                attempt.errorType = (diagnosis.errorType ?? .concept).rawValue
                try? modelContext.save()
                ProgressAutoExport.answerSaved(in: modelContext)
            } catch {
                guard !Task.isCancelled else { return }
                diagnosisError = "Couldn't get an explanation: \(error.localizedDescription)"
            }
        }
    }

    @ViewBuilder
    private var verdictCard: some View {
        let tint = verdictTint
        VStack(spacing: 4) {
            if let icon = verdictIcon {
                Image(systemName: icon)
                    .font(.title2)
                    .accessibilityHidden(true)
            }
            Text(verdictHeadline)
                .font(.title2.weight(.semibold))
            if let subtitle = verdictSubtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius)
                .fill(tint.opacity(0.14))
        )
        .foregroundStyle(tint)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(verdictAccessibilityLabel)
    }

    /// The question as it was asked, on the page that explains the answer.
    ///
    /// The result screen showed the verdict, the feedback and the key, and not
    /// the question. Inside a sitting there is no way back to it — the back
    /// button is hidden so an answer cannot be resubmitted — so reflecting on
    /// a miss meant remembering what had been asked. The stem and options are
    /// always shown; the vignette is one tap away because it is long and most
    /// reflection starts from the question, not the case.
    private var questionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Question")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(question.stem)
                .font(Theme.serif(.body, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            if question.type == .mc, let options = question.options, !options.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(question.sortedOptionKeys, id: \.self) { key in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(key).")
                                .font(.subheadline.weight(.semibold))
                            Text(options[key] ?? "")
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if key == question.correct {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Theme.success)
                                    .accessibilityLabel("Correct answer")
                            } else if key == attempt.selectedOption {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Theme.danger)
                                    .accessibilityLabel("Your choice")
                            }
                        }
                    }
                }
            }

            if let vignette = caseStudy?.vignette,
               !vignette.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                DisclosureGroup("Case vignette", isExpanded: $showVignette) {
                    VignetteView(
                        vignette: vignette,
                        isExpanded: .constant(true),
                        showsToggle: false
                    )
                    .padding(.top, 6)
                }
                .font(.subheadline)
                .accessibilityIdentifier("result.vignette")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cfaCard()
        .accessibilityIdentifier("result.question")
    }

    @ViewBuilder
    private var partScoresCard: some View {
        if !partScoreLines.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Part scores")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(Array(partScoreLines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "list.bullet.rectangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(line)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cfaCard()
        }
    }

    @ViewBuilder
    private var graderNotesCard: some View {
        if hasGraderNotes {
            VStack(alignment: .leading, spacing: 8) {
                Text("Grader notes")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let feedback = graderNotesBody, !feedback.isEmpty {
                    markdownText(feedback)
                } else if question.type == .mc, let correct = question.correct,
                          let rationale = question.rationales?[correct] {
                    Text(rationale)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cfaCard()
        }
    }

    /// Split out of `claudeFeedback` so the part list is a first-class card
    /// rather than a buried markdown heading, and so grader notes do not
    /// repeat it.
    private var partScoreLines: [String] {
        Self.partScoreLines(in: attempt.claudeFeedback)
    }

    private var graderNotesBody: String? {
        Self.feedbackWithoutPartScores(attempt.claudeFeedback)
    }

    private var hasGraderNotes: Bool {
        if let feedback = graderNotesBody, !feedback.isEmpty { return true }
        if question.type == .mc, let correct = question.correct,
           let rationale = question.rationales?[correct], !rationale.isEmpty {
            return true
        }
        return false
    }

    @ViewBuilder
    private var guidelineAnswerCard: some View {
        if question.type == .mc, let correct = question.correct {
            VStack(alignment: .leading, spacing: 8) {
                Text("Guideline answer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("**\(correct).** \(question.options?[correct] ?? "")")
                    .foregroundStyle(Theme.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cfaCard()
        } else if question.type == .essay, let model = question.modelAnswer, !model.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(attempt.grade == nil ? "Bundled guideline answer" : "Guideline answer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                markdownText(model)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cfaCard()
        }
    }

    private var yourAnswerCard: some View {
        DisclosureGroup("Your answer", isExpanded: $showYourAnswer) {
            VStack(alignment: .leading, spacing: 8) {
                if question.type == .mc, let selected = attempt.selectedOption {
                    Text("**\(selected).** \(question.options?[selected] ?? "")")
                } else if let essay = attempt.essayText {
                    Text(essay)
                }
                if let reasoning = attempt.reasoningText, !reasoning.isEmpty {
                    Text("Reasoning: \(reasoning)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if question.type == .mc, let rationales = question.rationales {
                    DisclosureGroup("All rationales", isExpanded: $showAllRationales) {
                        ForEach(question.sortedOptionKeys, id: \.self) { key in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("**\(key).** \(question.options?[key] ?? "")")
                                Text(rationales[key] ?? "")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
        .cfaCard()
    }

    private var footerRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            NamedQualitySelector(
                selected: Binding(
                    get: { selectedQuality ?? defaultQuality },
                    set: { selectedQuality = $0 }
                ),
                card: reviewCard
            )
            HStack {
                Spacer(minLength: 0)
                Button(nextButtonTitle) {
                    saveQualityAndContinue()
                }
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(.top, 4)
    }

    private var verdictTint: Color {
        if question.type == .essay,
           let earned = attempt.pointsEarned,
           let possible = attempt.pointsPossible,
           possible > 0 {
            let ratio = Double(earned) / Double(possible)
            if ratio >= 0.7 { return Theme.success }
            if ratio >= 0.4 { return Theme.warning }
            return Theme.danger
        }
        if let wasCorrect = attempt.wasCorrect {
            return wasCorrect ? Theme.success : Theme.danger
        }
        if question.type == .essay, let grade = attempt.grade {
            if grade >= 4 { return Theme.success }
            if grade >= 3 { return Theme.warning }
            return Theme.danger
        }
        return Theme.accent
    }

    private var verdictIcon: String? {
        if question.type == .essay, attempt.pointsEarned != nil {
            return "star.circle.fill"
        }
        if let wasCorrect = attempt.wasCorrect {
            return wasCorrect ? "checkmark.circle.fill" : "xmark.circle.fill"
        }
        return nil
    }

    private var verdictHeadline: String {
        if question.type == .essay,
           let earned = attempt.pointsEarned,
           let possible = attempt.pointsPossible,
           possible > 0 {
            return "\(earned)/\(possible) points"
        }
        if let wasCorrect = attempt.wasCorrect {
            return wasCorrect ? "Correct" : "Incorrect"
        }
        if question.type == .essay, let grade = attempt.grade {
            if let e = attempt.pointsEarned, let p = attempt.pointsPossible, p > 0 {
                return "\(e)/\(p) points"
            }
            return "Grade \(grade)/5"
        }
        if question.type == .essay, attempt.grade == nil {
            return "Grader unavailable"
        }
        return "Submitted"
    }

    private var verdictSubtitle: String? {
        if question.type == .essay,
           attempt.pointsEarned != nil,
           let grade = attempt.grade {
            return "Grade \(grade)/5"
        }
        if question.type == .mc,
           let selected = attempt.selectedOption,
           let correct = question.correct {
            return "You chose \(selected) · Answer \(correct)"
        }
        if question.type == .essay, attempt.grade == nil {
            return "The bundled key is shown below"
        }
        return nil
    }

    private var verdictAccessibilityLabel: String {
        [verdictHeadline, verdictSubtitle].compactMap { $0 }.joined(separator: ". ")
    }

    private var nextButtonTitle: String {
        if standalone || !sessionCoordinator.isActive {
            return "Done"
        }
        return sessionCoordinator.currentIndex + 1 < sessionCoordinator.questionIDs.count
            ? "Next →"
            : "Finish session"
    }

    /// Grader feedback is built as sections separated by blank lines, with
    /// bulleted points inside each. The default markdown parsing is
    /// inline-only and discards every newline, so the whole critique rendered
    /// as one run-on paragraph — "…required two.**Strengths**Correctly
    /// identifies…". Preserving whitespace keeps the structure.
    @ViewBuilder
    private func markdownText(_ text: String) -> some View {
        if let attributed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attributed)
        } else {
            Text(text)
        }
    }

    static func partScoreLines(in feedback: String?) -> [String] {
        guard let feedback, !feedback.isEmpty else { return [] }
        var lines: [String] = []
        var inSection = false
        for raw in feedback.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("**Part scores**") {
                inSection = true
                continue
            }
            if inSection {
                if line.hasPrefix("**") { break }
                if line.hasPrefix("- ") {
                    lines.append(String(line.dropFirst(2)))
                }
            }
        }
        return lines
    }

    static func feedbackWithoutPartScores(_ feedback: String?) -> String? {
        guard let feedback, !feedback.isEmpty else { return nil }
        var kept: [String] = []
        var inSection = false
        for raw in feedback.components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("**Part scores**") {
                inSection = true
                continue
            }
            if inSection {
                if trimmed.hasPrefix("**") {
                    inSection = false
                } else {
                    continue
                }
            }
            kept.append(raw)
        }
        let text = kept.joined(separator: "\n")
            .replacingOccurrences(of: "\n\n\n+", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private func saveQualityAndContinue() {
        guard !savedQuality else { return }
        let quality = ReviewRating.nearest(selectedQuality ?? defaultQuality).rawValue
        attempt.quality = quality

        if let card = reviewCard {
            ReviewScheduler.update(card: card, quality: quality)
        }

        sessionCoordinator.recordAttempt(attempt.id, questionID: attempt.questionId)
        try? modelContext.save()
        ProgressAutoExport.answerSaved(in: modelContext)
        savedQuality = true

        if standalone || !sessionCoordinator.isActive {
            dismiss()
            return
        }

        if sessionCoordinator.advance() {
            dismiss()
        } else {
            dismiss()
        }
    }
}
