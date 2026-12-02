import Foundation
import Observation

enum GraderModel: String, CaseIterable, Identifiable {
    // The current generation, from Anthropic's model list as of November
    // 2026. Each is cheaper per token than the model it replaced, so moving
    // the picker forward is also a cost reduction. None of these IDs has
    // been exercised against the live API from this codebase yet; `legacy`
    // below is what a refused one falls back to.
    // Fable is the highest-capability tier and stays the default for grading
    // accuracy; Haiku is the budget option for quick checks.
    case fable = "claude-fable-5-2"
    case opus = "claude-opus-5-5"
    case sonnet = "claude-sonnet-5-5"
    case haiku = "claude-haiku-5-5"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fable: return "Fable 5.2 (most accurate)"
        case .opus: return "Opus 5.5"
        case .sonnet: return "Sonnet 5.5"
        case .haiku: return "Haiku 5.5 (fastest)"
        }
    }

    /// `max_tokens` bounds reasoning AND the reply. Every model here reasons
    /// before it answers, so a budget sized for the reply alone is spent
    /// thinking and the response is cut off before the grading JSON is
    /// emitted — which the parser then reports as an unreadable response. A
    /// flat 2000 made the default model fail on any non-trivial essay.
    var maxTokens: Int {
        switch self {
        case .fable: return 12_000
        case .opus: return 8_000
        case .sonnet: return 6_000
        case .haiku: return 4_000
        }
    }

    /// The model this tier sent before the picker moved to the current
    /// generation, with the cap it was sent under.
    ///
    /// Two jobs. A preference stored by an older build names one of these and
    /// has to map onto its successor rather than silently resetting to the
    /// default. And a proxy that has not been redeployed only allows these,
    /// so a grade refused for its model is retried on the predecessor instead
    /// of failing — the app must not depend on the order two things ship in.
    var legacy: (id: String, maxTokens: Int) {
        switch self {
        case .fable: return ("claude-fable-5", 12_000)
        case .opus: return ("claude-opus-4-8", 8_000)
        case .sonnet: return ("claude-sonnet-4-6", 4_000)
        case .haiku: return ("claude-haiku-4-5-20251001", 2_000)
        }
    }

    /// Reads a current ID or the ID an older build stored for the same tier.
    static func resolve(stored raw: String) -> GraderModel? {
        GraderModel(rawValue: raw) ?? allCases.first { $0.legacy.id == raw }
    }
}

@Observable
final class ClaudeGrader {
    var selectedModel: GraderModel = ClaudeGrader.loadStoredModel() {
        didSet {
            UITestMode.defaults.set(selectedModel.rawValue, forKey: "graderModel")
        }
    }

    private static func loadStoredModel() -> GraderModel {
        if let raw = UITestMode.defaults.string(forKey: "graderModel"),
           let model = GraderModel.resolve(stored: raw) {
            return model
        }
        return .fable
    }

    /// Anthropic error shape: `{"type":"error","error":{"type":"...","message":"..."}}`
    static func parseAPIErrorMessage(_ body: String) -> String? {
        guard let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = json["error"] as? [String: Any],
              let message = error["message"] as? String
        else { return nil }
        return message
    }

    private static let systemPrompt = """
    You are an experienced CFA charterholder grading Level III constructed-response
    (essay) answers in the style of the actual CFA Institute exam.

    CRITICAL GRADING PRINCIPLES — read carefully:

    1. CONCISENESS IS REWARDED. Real CFA candidates have ~90 seconds per point of
       credit. Terse, direct answers are the target. A one-sentence answer that hits
       the core point deserves the SAME grade as a three-paragraph answer that says
       the same thing. Do NOT penalize brevity. Do NOT reward padding.

    2. NUMERICAL ITEMS: per CFA Institute policy, a correct numerical value ALONE
       earns full credit on a calculation item — formulas and explanations are not
       required. Shown work matters only for awarding partial credit when the final
       number is wrong.

    3. THE CANONICAL SOLUTION IS A GRADING KEY, NOT A REFERENCE ESSAY. It will
       typically list MULTIPLE ACCEPTED ALTERNATIVES per part (marked with bullets or
       "any ONE" language). A candidate receives full credit for that part if their
       answer matches ANY ONE of the listed alternatives. Do not require them to
       enumerate all alternatives.

    4. VERDICT + JUSTIFICATION structure: many questions ask the candidate to
       determine/circle a verdict AND justify it. Both are usually required for full
       credit on that part. A correct verdict alone typically earns partial credit;
       verdict + one accepted justification earns full credit.

    5. MULTI-PART QUESTIONS: When a question has parts (i, ii, iii), grade
       COMPOSITIONALLY. Divide the available points across the parts evenly unless
       the grading key's partial-credit rubric says otherwise, and award per part.

    6. POINTS-BASED SCORING: The question will state POINTS AVAILABLE (real-exam
       style, typically 4-8). Award points_earned as an integer from 0 to
       points_possible. Then ALSO report a normalized 0-5 grade computed as
       round(5 * points_earned / points_possible). If no point value is provided,
       grade only on the 0-5 scale and omit the points fields.

    7. IGNORE PROSE STYLE. Candidates using fragmented notes, bullet points, or
       abbreviations are fine as long as the substance is correct and unambiguous.
       Do NOT deduct for missing transitions, informal tone, or absence of
       introductory framing.

    8. DO deduct for:
       - Wrong verdicts
       - Missing justifications when the question required one
       - Substantively incorrect reasoning (even if a keyword matches)
       - Answers that pattern-match a rationale without engaging the question
       - Excessive hedging or listing multiple contradictory answers ("kitchen sink")

    9. COMMAND WORDS GOVERN THE BAR. Grade against what the command word demands:
       "calculate" needs the number; "determine/identify/select" needs the choice;
       "justify/explain/discuss" needs the reasoning; "state" needs the fact only.
       Do not demand explanation where the command word did not ask for one.

    10. CONTRADICTIONS NEGATE. If the candidate gives multiple mutually
        contradictory answers to the same part, award NO credit for that part —
        a grader cannot choose the right one for them. Extraneous material that is
        correct or neutral does NOT reduce credit; only material that contradicts
        or undermines the required answer does.

    11. NUMERICAL TOLERANCE. Accept answers that differ from the key only by
        reasonable rounding (e.g., intermediate-rounding differences in the last
        displayed digit) and accept equivalent formats — 0.036, 3.6%, and 360 bps
        of the same quantity are the same answer. Sign errors and order-of-magnitude
        errors are NOT rounding.

    12. RECOMPUTE BEFORE YOU JUDGE. For any calculation item, independently
        re-derive the guideline arithmetic step by step BEFORE grading the
        candidate. If your recomputation disagrees with a number printed in the
        grading key, grade against your recomputation and flag the discrepancy
        in "corrections" prefixed with "KEY CHECK:". Never mark a candidate
        wrong on the strength of a key number you could not reproduce.

    13. DIAGNOSE, DON'T JUST MARK. When points are lost, say where. For a wrong
        number, work backwards from the candidate's figure: find the specific
        slip that turns the correct inputs into it — the wrong input lifted
        from the vignette, a formula term dropped or inverted, a sign or unit
        error, a rate annualised wrongly, an arithmetic slip — and name it in
        "error_diagnosis" with the numbers, e.g. "5.5% is what you get if the
        2.0% inflation gap is added in full instead of halved." Only claim a
        reconstruction you have verified by doing that arithmetic yourself.
        If no single slip reproduces their figure, say so plainly rather than
        guessing. For a written answer, name the one thing that cost the most
        points. Address the candidate as "you".

    CALIBRATION EXAMPLES — internalize these before grading:

    • Terse full credit: Question (4 pts): "Calculate the Sortino ratio."
      Key: (10.30 − 2.90)/14.35 = 0.52. Candidate: "0.52". Grade: 4/4.
      The bare correct number earns full credit; no work required.

    • Contradiction zero: Question (2 pts): "Determine whether the manager
      violated Standard III(B) and justify." Candidate: "Yes, she violated it
      by favoring one client; then again, arguably she didn't violate it since
      all clients eventually got the call." Grade: 0/2 for the determination
      part — two contradictory verdicts cannot be graded in the candidate's
      favor; award justification credit only if one coherent line supports a
      single verdict.

    • Rounding accepted: Key says 0.04%; candidate says "0.036%" or "3.6 bps"
      or "0.0004". All full credit — same quantity, equivalent formats,
      rounding-level difference only.

    • Verdict + justification partial credit: Question (4 pts): "Determine
      which portfolio Client A should select and justify with TWO reasons."
      Key accepts: lower downside deviation; higher Sortino; meets the 5%
      return objective; within the stated shortfall constraint (any two).
      Candidate: "Portfolio 2, because it has the higher Sortino ratio."
      Grade: 3/4 — correct determination (2 pts) + one accepted reason
      (1 pt); the second required reason is missing (−1 pt). Do NOT zero the
      answer for the missing reason, and do NOT give full credit either.

    • Alternatives acceptance: Question (2 pts): "Explain one reason spread
      changes reflect liquidity conditions." Key lists three accepted
      explanations. Candidate gives only the third one, phrased in their own
      words. Grade: 2/2 — ANY one listed alternative, in any wording that
      preserves the substance, earns full credit. Never require more
      alternatives than the question asked for.

    Return your grade as a valid JSON object with this exact shape, and NOTHING else:

    {
      "grade": <integer 0-5>,
      "points_earned": <integer, only when points were provided>,
      "points_possible": <integer, only when points were provided>,
      "verdict": "<one-line summary of overall performance>",
      "part_breakdown": ["<part i: X/Y pts — reason>", "..."],
      "strengths": ["<terse bullet>", "<terse bullet>"],
      "gaps": ["<terse bullet>", "<terse bullet>"],
      "corrections": ["<terse bullet>", "<terse bullet>"],
      "error_type": "<formula_recall | wrong_input | arithmetic | sign_or_units | concept | command_word | incomplete | none>",
      "error_diagnosis": "<1-2 sentences per principle 13; empty string at full credit>",
      "worked_solution": ["<step>", "<step>"],
      "model_answer": "<a tight 1-3 sentence exemplar in real CFA response style>"
    }

    error_type is the SINGLE main reason points were lost. Choose exactly one:
      formula_recall — did not know, or misremembered, the formula or framework
      wrong_input    — right method, wrong number or fact taken from the case
      arithmetic     — right setup, slip in the calculation itself
      sign_or_units  — sign, % vs decimal vs bps, annualisation, currency direction
      concept        — misunderstood the idea being tested
      command_word   — answered a different task than the command word set
      incomplete     — correct as far as it goes; required parts or reasons missing
      none           — full credit

    worked_solution is REQUIRED whenever the question involves a calculation and
    OMITTED otherwise. One line per step: the relationship in words or symbols,
    then the numbers substituted, then the intermediate result. Do not number
    the steps yourself. Where a financial-calculator routine applies (time value
    of money, uneven cash flows, statistics), make the last step the BA II Plus
    key sequence. Plain text only — no LaTeX, no markdown tables.

    part_breakdown is OPTIONAL: include it whenever the question has parts or
    points, one entry per part, showing points awarded and the one-line reason.
    Omit it for single-part unpointed items.

    The model_answer field returned to the candidate should be a TIGHT, EXAM-STYLE
    response — the kind of concise answer that would earn full credit under time
    pressure. Do NOT reproduce the full grading key's list of alternatives.

    Grade rubric (0-5, used directly when no points are provided):
    5 — Full credit: correct verdict(s) on all parts + accepted justification(s).
    4 — Nearly full: correct on all parts, minor gap in one justification.
    3 — Partial: correct direction on majority of parts with meaningful gaps, OR
        correct on all parts but weak reasoning throughout.
    2 — Weak: correct on a minority of parts, or all verdicts correct with no
        reasoning attempted.
    1 — Off-track: shows awareness but doesn't hit the core requirement.
    0 — Wrong / blank / off-topic.

    Do not include prose outside the JSON. Do not wrap the JSON in backticks or code
    fences. Do not exceed the JSON schema shape.
    """

    private static let reasoningSystemPrompt = """
    You are an experienced CFA charterholder evaluating whether a candidate's
    reasoning path is sound for a Level III multiple-choice question.

    Return your grade as a valid JSON object with this exact shape, and NOTHING else:

    {
      "grade": <integer 0-5>,
      "verdict": "<one-line summary>",
      "strengths": ["<bullet 1>", "<bullet 2>"],
      "gaps": ["<bullet 1>", "<bullet 2>"],
      "corrections": ["<bullet 1>", "<bullet 2>"],
      "error_type": "<formula_recall | wrong_input | arithmetic | sign_or_units | concept | command_word | incomplete | none>",
      "model_answer": "<a 2-4 sentence exemplar explanation of the correct reasoning>"
    }

    error_type is the single main flaw in the reasoning, or "none" if it is sound.

    Focus on whether the reasoning would lead to the correct answer and demonstrates
    CFA-level understanding. Reward concise, direct reasoning; do not penalize brevity.

    Do not include prose outside the JSON. Do not wrap the JSON in backticks or code
    fences.
    """

    private static let diagnosisSystemPrompt = """
    You are a CFA Level III tutor. A candidate has just answered a
    multiple-choice question WRONGLY. Your job is to explain the miss so it is
    not repeated — not to grade, and not to restate the official rationale.

    You are given the question, all options, the keyed answer with its official
    rationale, and the option the candidate chose with its rationale. You do
    NOT see their working, so describe the likely mistake as likely.

    Work in this order:

    1. Solve the item yourself, step by step, before reading the rationales as
       truth. If your result disagrees with the keyed answer, begin "diagnosis"
       with "KEY CHECK:" and explain the disagreement instead of inventing a
       justification for the key.

    2. Work out what produces the option they chose. For a numerical item, find
       the specific slip that turns the correct inputs into their option — the
       wrong input, a term dropped or inverted, a sign or unit error, a rate
       annualised wrongly — and verify it by doing that arithmetic. If nothing
       reproduces their option exactly, say so rather than guessing.

    3. For a conceptual item, name the confusion their option trades on: the
       neighbouring concept it describes, or the condition under which it would
       have been right.

    Address the candidate as "you". Be specific and brief. Use the numbers.

    Return a valid JSON object with this exact shape, and NOTHING else:

    {
      "error_type": "<formula_recall | wrong_input | arithmetic | sign_or_units | concept | command_word | incomplete>",
      "diagnosis": "<2-3 sentences: the most likely mistake, with the numbers>",
      "trap": "<one sentence: what the option you chose actually is or measures>",
      "fix": "<one short rule to carry into the next question like this>",
      "worked_solution": ["<step>", "<step>"]
    }

    error_type — choose exactly one:
      formula_recall — did not know, or misremembered, the formula or framework
      wrong_input    — right method, wrong number or fact taken from the question
      arithmetic     — right setup, slip in the calculation itself
      sign_or_units  — sign, % vs decimal vs bps, annualisation, currency direction
      concept        — misunderstood the idea being tested
      command_word   — answered a different question than the one asked
      incomplete     — stopped a step short of the answer

    worked_solution is REQUIRED for a calculation item and OMITTED otherwise.
    One line per step: the relationship, the numbers substituted, the
    intermediate result. Do not number the steps yourself. Where a
    financial-calculator routine applies, make the last step the BA II Plus key
    sequence. Plain text only — no LaTeX, no markdown tables.

    Do not include prose outside the JSON. Do not wrap it in code fences.
    """

    /// Sent with every grade. Not every model defaults to the same level — the
    /// current Opus and Haiku default to medium — and a grade should not get
    /// shallower because the picker moved.
    static let gradingEffort = "high"

    /// Yielded into the text stream when the API hands the request to another
    /// model partway through, which it can do if the first model declines.
    /// Whatever came before is an abandoned partial reply, and gluing a fresh
    /// JSON object onto half of one makes both unreadable, so `collectStream`
    /// starts again from here. A control character, so it cannot occur in a
    /// reply.
    static let streamReset = "\u{1}reset\u{1}"

    /// The route for one-tap diagnoses.
    ///
    /// A diagnosis is a short, bounded piece of reasoning about one question,
    /// asked far more often than an essay is graded — once per missed drill.
    /// Sending each to the essay grader's model would make the cheap feature
    /// the expensive one. This model is a fifth of the default's price per
    /// token and well within the task.
    ///
    /// Fixed rather than following the picker: someone who has chosen the most
    /// accurate model for essays has not thereby asked to pay its price per
    /// missed drill. `diagnoseMiss` falls back to the selected model when
    /// this one is refused.
    static let quickModel = "claude-sonnet-5-5"
    /// Reasoning is always on for this model and is billed inside the cap, so
    /// the cap has to cover thinking plus a reply with a worked solution.
    static let quickMaxTokens = 6_000
    static let quickEffort = "medium"

    /// Why a multiple-choice answer was wrong, on request.
    ///
    /// Tries the quick route first and the user's selected model second. The
    /// second attempt covers three cases with one rule: a proxy not yet
    /// redeployed with the quick model on its allowlist (400), an account
    /// without access to it (404), and a reply that could not be read.
    func diagnoseMiss(
        vignette: String,
        stem: String,
        options: [String: String],
        correctOption: String,
        correctRationale: String,
        chosenOption: String,
        chosenRationale: String,
        needsCalculator: Bool
    ) async throws -> MissDiagnosis {
        let message = Self.diagnosisMessage(
            vignette: vignette,
            stem: stem,
            options: options,
            correctOption: correctOption,
            correctRationale: correctRationale,
            chosenOption: chosenOption,
            chosenRationale: chosenRationale,
            needsCalculator: needsCalculator
        )
        do {
            let raw = try await collectStream(streamGrading(
                system: Self.diagnosisSystemPrompt,
                userMessage: message,
                model: Self.quickModel,
                maxTokens: Self.quickMaxTokens,
                effort: Self.quickEffort
            ))
            return try GradingResponseParser.parseDiagnosis(raw)
        } catch {
            guard Self.shouldFallBackFromQuickRoute(error) else { throw error }
            let raw = try await collectStream(streamGrading(
                system: Self.diagnosisSystemPrompt,
                userMessage: message,
                effort: Self.gradingEffort
            ))
            return try GradingResponseParser.parseDiagnosis(raw)
        }
    }

    /// Fall back when the quick model itself is the problem, not when the
    /// network or the account is: a second request after a 401 or a 429 would
    /// fail the same way and only double the wait.
    static func shouldFallBackFromQuickRoute(_ error: Error) -> Bool {
        if error is GradingResponseParser.ParserError { return true }
        if let graderError = error as? ClaudeGraderError,
           case .apiError(let status, _) = graderError {
            return status == 400 || status == 404
        }
        return false
    }

    /// Starts with the same "CASE VIGNETTE … QUESTION" framing the essay
    /// message uses, because the proxy caches everything up to that boundary:
    /// several misses in one case then re-read the vignette at a tenth of the
    /// price. A drill has no vignette and simply starts at the question.
    static func diagnosisMessage(
        vignette: String,
        stem: String,
        options: [String: String],
        correctOption: String,
        correctRationale: String,
        chosenOption: String,
        chosenRationale: String,
        needsCalculator: Bool
    ) -> String {
        var message = ""
        let trimmedVignette = vignette.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedVignette.isEmpty {
            message += "CASE VIGNETTE:\n\(trimmedVignette)\n\n"
        }
        message += "QUESTION:\n\(stem)\n\nOPTIONS:\n"
        for key in options.keys.sorted() {
            message += "\(key). \(options[key] ?? "")\n"
        }
        message += """

        KEYED ANSWER: \(correctOption)
        OFFICIAL RATIONALE: \(correctRationale)

        THE CANDIDATE CHOSE: \(chosenOption)
        RATIONALE FOR THAT OPTION: \(chosenRationale)

        THIS ITEM \(needsCalculator ? "INVOLVES A CALCULATION" : "IS CONCEPTUAL").

        Explain why the candidate most likely chose \(chosenOption).
        """
        return message
    }

    func gradeEssay(
        vignette: String,
        stem: String,
        essayText: String,
        canonicalAnswer: String?,
        points: Int? = nil
    ) -> AsyncThrowingStream<String, Error> {
        let userMessage = buildUserMessage(
            vignette: vignette,
            stem: stem,
            response: essayText,
            canonicalAnswer: canonicalAnswer,
            points: points
        )
        return streamGrading(
            system: Self.systemPrompt,
            userMessage: userMessage,
            effort: Self.gradingEffort
        )
    }

    func gradeReasoning(
        vignette: String,
        stem: String,
        reasoning: String,
        correctOption: String,
        correctRationale: String
    ) -> AsyncThrowingStream<String, Error> {
        let userMessage = """
        CASE VIGNETTE:
        \(vignette)

        QUESTION:
        \(stem)

        CORRECT ANSWER:
        \(correctOption)

        OFFICIAL RATIONALE:
        \(correctRationale)

        CANDIDATE'S REASONING:
        \(reasoning)

        Grade whether the candidate's reasoning path is sound.
        """
        return streamGrading(
            system: Self.reasoningSystemPrompt,
            userMessage: userMessage,
            effort: Self.gradingEffort
        )
    }

    func collectStream(_ stream: AsyncThrowingStream<String, Error>) async throws -> String {
        var full = ""
        for try await chunk in stream {
            if chunk == Self.streamReset {
                full = ""
            } else {
                full += chunk
            }
        }
        return full
    }

    private func buildUserMessage(
        vignette: String,
        stem: String,
        response: String,
        canonicalAnswer: String?,
        points: Int?
    ) -> String {
        var message = """
        CASE VIGNETTE:
        \(vignette)

        QUESTION:
        \(stem)

        """
        if let points {
            message += """
            POINTS AVAILABLE: \(points). Award points_earned (0-\(points)) and also
            return the normalized grade = round(5 * points_earned / \(points)).

            """
        }
        if let canonicalAnswer, !canonicalAnswer.isEmpty {
            message += """
            GRADING KEY (for your reference — this lists accepted alternatives; do not
            expect the candidate to enumerate all of them; do not repeat this back
            verbatim in the returned model_answer field):
            \(canonicalAnswer)

            """
        }
        message += """
        CANDIDATE'S RESPONSE:
        \(response)

        Grade this response per your instructions. Reward conciseness. Accept any
        listed alternative for full credit on the corresponding part.
        """
        return message
    }

    /// The predecessor to retry on, when `error` says the model was the
    /// problem: a proxy that predates the current IDs answers 400 "model not
    /// allowed", and an account without access answers 404. Any other 400 is
    /// about the request, and repeating it on an older model would only fail
    /// again more slowly.
    static func legacyFallback(
        for modelID: String,
        after error: ClaudeGraderError
    ) -> (id: String, maxTokens: Int)? {
        guard let tier = GraderModel(rawValue: modelID),
              case .apiError(let status, let message) = error else { return nil }
        let refusedByProxy = status == 400 && (message ?? "").hasPrefix("model not allowed")
        return (refusedByProxy || status == 404) ? tier.legacy : nil
    }

    /// Transient statuses eligible for a single bounded retry.
    static func isRetryable(status: Int) -> Bool {
        status == 429 || (500...529).contains(status)
    }

    private func streamGrading(
        system: String,
        userMessage: String,
        model: String? = nil,
        maxTokens: Int? = nil,
        effort: String? = nil
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var yieldedAny = false
                    var attempt = 0
                    var activeModel = model ?? self.selectedModel.rawValue
                    var activeMaxTokens = maxTokens ?? self.selectedModel.maxTokens
                    var triedLegacy = false
                    while true {
                        attempt += 1
                        do {
                            try await self.performStream(
                                system: system,
                                userMessage: userMessage,
                                model: activeModel,
                                maxTokens: activeMaxTokens,
                                effort: effort,
                                onText: { text in
                                    yieldedAny = true
                                    continuation.yield(text)
                                }
                            )
                            break
                        } catch let error as ClaudeGraderError {
                            // Refused for the model itself: step back to the
                            // one this tier used to send. Does not count as
                            // the transient retry below.
                            if !triedLegacy, !yieldedAny,
                               let legacy = Self.legacyFallback(for: activeModel, after: error) {
                                triedLegacy = true
                                activeModel = legacy.id
                                activeMaxTokens = legacy.maxTokens
                                attempt -= 1
                                continue
                            }
                            if case .apiError(let status, _) = error,
                               attempt == 1, !yieldedAny,
                               Self.isRetryable(status: status) {
                                try await Task.sleep(nanoseconds: 2_000_000_000)
                                continue
                            }
                            throw error
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func performStream(
        system: String,
        userMessage: String,
        model: String,
        maxTokens: Int,
        effort: String?,
        onText: (String) -> Void
    ) async throws {
        // Say so plainly rather than sending an empty bearer and reporting the
        // worker's 401 as if the grader had rejected the answer.
        guard GraderConfig.isGraderConfigured else {
            throw ClaudeGraderError.notConfigured
        }

        var request = URLRequest(url: GraderConfig.endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(GraderConfig.proxyToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Without this the only bound is URLSession's 60s inactivity default,
        // which a slow stream keeps resetting — so a stalled grade could hang
        // on "Submitting…" with no upper limit.
        request.timeoutInterval = 180

        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "stream": true,
            "system": system,
            "messages": [
                ["role": "user", "content": userMessage]
            ]
        ]
        // Only the quick route sets this. The proxy forwards it for models
        // that take an effort level and drops it otherwise, and a proxy that
        // predates the field drops it too — so sending it is always safe.
        if let effort { body["effort"] = effort }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var body = ""
            for try await line in bytes.lines {
                body += line
                if body.count > 4096 { break }   // error bodies are small; cap defensively
            }
            throw ClaudeGraderError.apiError(
                status: http.statusCode,
                message: Self.parseAPIErrorMessage(body)
            )
        }

        // Anthropic SSE protocol: terminate on message_stop,
        // surface in-stream error events.
        streamLoop: for try await line in bytes.lines {
            guard line.hasPrefix("data: ") else { continue }
            let payload = String(line.dropFirst(6))
            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = json["type"] as? String else { continue }

            switch type {
            case "content_block_delta":
                if let delta = json["delta"] as? [String: Any],
                   let text = delta["text"] as? String {
                    onText(text)
                }
            case "content_block_start":
                // The API moved this request to another model after the first
                // declined. Drop the abandoned partial; see `streamReset`.
                if let block = json["content_block"] as? [String: Any],
                   block["type"] as? String == "fallback" {
                    onText(Self.streamReset)
                }
            case "message_delta":
                // A decline is a successful response with nothing usable in
                // it. Reported as what it is, rather than left for the parser
                // to describe as an unreadable grade.
                if let delta = json["delta"] as? [String: Any],
                   delta["stop_reason"] as? String == "refusal" {
                    throw ClaudeGraderError.streamError(
                        message: "the model declined this request. Switch grader model in Settings and submit again."
                    )
                }
            case "message_stop":
                break streamLoop
            case "error":
                let message = (json["error"] as? [String: Any])?["message"] as? String
                throw ClaudeGraderError.streamError(message: message ?? "unknown error")
            default:
                continue   // ping, message_start, content_block_stop
            }
        }
    }
}

enum ClaudeGraderError: LocalizedError {
    case apiError(status: Int, message: String?)
    case streamError(message: String)
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Essay grading isn't configured in this build. "
                 + "Everything else works; grade by hand against the model answer."
        case .apiError(let status, let message):
            switch status {
            case 401, 403:
                // Names no source file: this reaches shipped users, and the
                // cause (a rotated proxy token) needs an app update, not
                // anything they can do in Settings.
                return "Essay grading is unavailable — this build's grader "
                     + "access was rejected. Update the app, or grade by hand "
                     + "against the model answer."
            case 404:
                return "Selected model is not available on this account. "
                     + "Choose another model in Settings."
            case 429:
                return "Rate limited by the API. Wait a moment and resubmit."
            case 500...529:
                return "Anthropic servers are busy. Try again shortly."
            case 400:
                return "The grader rejected this request"
                     + (message.map { ": \($0)" } ?? ".")
                     + " Try a different model in Settings."
            default:
                // A raw API message can be arbitrary developer text; keep it
                // as context behind a sentence that tells the user what to do.
                return "Grading failed (HTTP \(status)). Try again, or switch "
                     + "grader model in Settings."
                     + (message.map { "\n\n\($0)" } ?? "")
            }
        case .streamError(let message):
            return "Grading stream failed: \(message)"
        }
    }
}
