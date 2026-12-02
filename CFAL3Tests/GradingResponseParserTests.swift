import XCTest
@testable import CFAL3

final class GradingResponseParserTests: XCTestCase {
    private let goldenJSON = """
    {
      "grade": 4,
      "verdict": "Strong answer with a minor gap.",
      "strengths": ["Correct core concept"],
      "gaps": ["Missing tax detail"],
      "corrections": ["Clarify IPS constraint"],
      "model_answer": "A concise exemplar."
    }
    """

    func testParsesGoldenJSON() throws {
        let result = try GradingResponseParser.parse(goldenJSON)
        XCTAssertEqual(result.grade, 4)
        XCTAssertEqual(result.verdict, "Strong answer with a minor gap.")
        XCTAssertEqual(result.strengths, ["Correct core concept"])
        XCTAssertEqual(result.modelAnswer, "A concise exemplar.")
    }

    func testParsesJSONWrappedInCodeFences() throws {
        let wrapped = """
        ```json
        \(goldenJSON)
        ```
        """
        let result = try GradingResponseParser.parse(wrapped)
        XCTAssertEqual(result.grade, 4)
    }

    func testThrowsForTruncatedJSON() {
        XCTAssertThrowsError(try GradingResponseParser.parse("{ \"grade\": 3,")) { error in
            XCTAssertEqual(error as? GradingResponseParser.ParserError, .invalidJSON)
        }
    }

    func testThrowsForEmptyInput() {
        XCTAssertThrowsError(try GradingResponseParser.parse("   ")) { error in
            XCTAssertEqual(error as? GradingResponseParser.ParserError, .empty)
        }
    }

    func testParsesPointsBasedJSON() throws {
        let json = """
        {
          "grade": 4,
          "points_earned": 5,
          "points_possible": 6,
          "verdict": "Strong with one gap.",
          "strengths": ["Correct verdict on part ii"],
          "gaps": ["Thin justification on part iii"],
          "corrections": ["Add UIP reasoning for Denmark"],
          "model_answer": "Correct / Incorrect / Correct with brief justifications."
        }
        """
        let result = try GradingResponseParser.parse(json)
        XCTAssertEqual(result.pointsEarned, 5)
        XCTAssertEqual(result.pointsPossible, 6)
        XCTAssertEqual(result.pointsSummary, "5/6 points")
        XCTAssertTrue(result.feedbackMarkdown.contains("5/6 points"))
    }

    func testParsesPartBreakdownAndSurfacesItInFeedback() throws {
        let json = """
        {
          "grade": 4,
          "points_earned": 5,
          "points_possible": 6,
          "verdict": "Strong with one gap.",
          "part_breakdown": [
            "part i: 2/2 pts — correct determination",
            "part ii: 3/4 pts — missing the second justification"
          ],
          "strengths": ["Correct verdict on part i"],
          "gaps": ["Thin justification on part ii"],
          "corrections": ["Add the second accepted reason"],
          "model_answer": "Correct with two brief justifications."
        }
        """
        let result = try GradingResponseParser.parse(json)
        XCTAssertEqual(result.partBreakdown.count, 2)
        XCTAssertTrue(result.feedbackMarkdown.contains("**Part scores**"))
        XCTAssertTrue(result.feedbackMarkdown.contains("part i: 2/2 pts"))
        XCTAssertTrue(result.feedbackMarkdown.contains("5/6 points"))

        let lines = GradingResultView.partScoreLines(in: result.feedbackMarkdown)
        XCTAssertEqual(lines, result.partBreakdown)
        let remainder = GradingResultView.feedbackWithoutPartScores(result.feedbackMarkdown) ?? ""
        XCTAssertFalse(remainder.contains("Part scores"))
        XCTAssertTrue(remainder.contains("Strengths"))
    }

    func testMissingPartBreakdownDoesNotFailParse() throws {
        let result = try GradingResponseParser.parse(goldenJSON)
        XCTAssertTrue(result.partBreakdown.isEmpty)
        XCTAssertFalse(result.feedbackMarkdown.contains("Part scores"))
    }

    // MARK: - Diagnosis fields

    func testParsesErrorTypeDiagnosisAndWorkedSolution() throws {
        let json = """
        {
          "grade": 2,
          "points_earned": 2,
          "points_possible": 4,
          "verdict": "Right method, wrong figure.",
          "strengths": ["Correct formula"],
          "gaps": [],
          "corrections": ["Halve the inflation gap"],
          "error_type": "wrong_input",
          "error_diagnosis": "5.5% is what you get if the 2.0% gap is added in full.",
          "worked_solution": ["Gap = 1.5% - 3.5% = -2.0%", "Target = 2.5% + 1.5% - 1.0% + 0.5% = 3.5%"],
          "model_answer": "3.5%"
        }
        """
        let result = try GradingResponseParser.parse(json)
        XCTAssertEqual(result.errorType, .wrongInput)
        XCTAssertEqual(result.workedSolution.count, 2)

        let markdown = result.feedbackMarkdown
        XCTAssertTrue(markdown.contains("**What went wrong**\n5.5% is what you get"))
        XCTAssertTrue(markdown.contains("**Worked solution**\n1. Gap = 1.5%"))
        XCTAssertTrue(markdown.contains("\n2. Target = 2.5%"))

        // The diagnosis sits above the strengths, where it is read first, and
        // the part-score splitter must still find its own section and no more.
        let diagnosisAt = try XCTUnwrap(markdown.range(of: "What went wrong"))
        let strengthsAt = try XCTUnwrap(markdown.range(of: "Strengths"))
        XCTAssertLessThan(diagnosisAt.lowerBound, strengthsAt.lowerBound)
    }

    /// A grade written before these fields existed, or by a model that left
    /// them out, has to parse exactly as it always did.
    func testTheNewFieldsAreOptional() throws {
        let result = try GradingResponseParser.parse(goldenJSON)
        XCTAssertNil(result.errorType)
        XCTAssertEqual(result.errorDiagnosis, "")
        XCTAssertTrue(result.workedSolution.isEmpty)
        XCTAssertFalse(result.feedbackMarkdown.contains("What went wrong"))
        XCTAssertFalse(result.feedbackMarkdown.contains("Worked solution"))
    }

    /// The category is a convenience on top of the grade. A value outside the
    /// set, or the wrong JSON type, must cost the tag and nothing else.
    func testAnUnusableErrorTypeNeverFailsTheGrade() throws {
        for bad in ["\"rounding\"", "7", "null", "[\"concept\"]"] {
            let json = """
            {"grade": 3, "verdict": "ok", "error_type": \(bad), "worked_solution": "not a list"}
            """
            let result = try GradingResponseParser.parse(json)
            XCTAssertEqual(result.grade, 3, "error_type \(bad) broke the parse")
            XCTAssertNil(result.errorType, "error_type \(bad) should not map to a category")
            XCTAssertTrue(result.workedSolution.isEmpty)
        }
    }

    func testErrorTypeSpellingIsReadLeniently() {
        XCTAssertEqual(GradingErrorType.parse("wrong_input"), .wrongInput)
        XCTAssertEqual(GradingErrorType.parse(" Wrong Input "), .wrongInput)
        XCTAssertEqual(GradingErrorType.parse("sign-or-units"), .signOrUnits)
        XCTAssertEqual(GradingErrorType.parse("NONE"), GradingErrorType.none)
        XCTAssertNil(GradingErrorType.parse("careless"))
        XCTAssertNil(GradingErrorType.parse(nil))
    }

    func testEveryErrorTypeHasADistinctLabel() {
        let labels = GradingErrorType.allCases.map(\.label)
        XCTAssertEqual(Set(labels).count, labels.count)
        XCTAssertFalse(labels.contains(""))
    }

    /// Steps are arithmetic, so they start with numbers that are not step
    /// numbers. Mutation: let the pattern accept a marker with no space after
    /// it, and "2.5% + 1.5%" loses its "2.".
    func testNumberingStripsOnlyRealStepMarkers() {
        let out = GradingResult.numbered([
            "Step 1: find the gap",
            "2) halve it",
            "3. add the terms",
            "2.5% + 1.5% = 4.0%",
            "3 - 1 = 2",
            "0.5 x (-2.0%) = -1.0%",
        ])
        XCTAssertEqual(out, """
        1. find the gap
        2. halve it
        3. add the terms
        4. 2.5% + 1.5% = 4.0%
        5. 3 - 1 = 2
        6. 0.5 x (-2.0%) = -1.0%
        """)
    }

    /// A brace inside a string is text. Counting it as structure cut the
    /// object short as soon as a step quoted set notation.
    func testBracesInsideStringsDoNotEndTheObject() throws {
        let raw = """
        Here is the grade:
        {"grade": 4, "verdict": "close", "worked_solution": ["weights in {0.6, 0.4}", "a stray } and an escaped \\" quote"], "model_answer": "x"}
        Hope that helps.
        """
        let result = try GradingResponseParser.parse(raw)
        XCTAssertEqual(result.grade, 4)
        XCTAssertEqual(result.workedSolution.count, 2)
        XCTAssertEqual(result.modelAnswer, "x")
    }

    // MARK: - Miss diagnosis

    func testParsesAMissDiagnosis() throws {
        let json = """
        ```json
        {
          "error_type": "sign_or_units",
          "diagnosis": "You most likely left the 6-month rate unannualised.",
          "trap": "Option B is the periodic rate, not the annual one.",
          "fix": "Check the period of every rate before combining them.",
          "worked_solution": ["Step 1: 1.8% x 2 = 3.6%"]
        }
        ```
        """
        let diagnosis = try GradingResponseParser.parseDiagnosis(json)
        XCTAssertEqual(diagnosis.errorType, .signOrUnits)

        let markdown = diagnosis.feedbackMarkdown
        XCTAssertTrue(markdown.hasPrefix("**Why you missed it**\nYou most likely"))
        XCTAssertTrue(markdown.contains("**What your option actually is**"))
        XCTAssertTrue(markdown.contains("**Worked solution**\n1. 1.8% x 2 = 3.6%"))
        XCTAssertTrue(markdown.contains("**Next time**\nCheck the period"))
    }

    func testAConceptualDiagnosisShowsNoEmptySections() throws {
        let diagnosis = try GradingResponseParser.parseDiagnosis(
            #"{"error_type": "concept", "diagnosis": "You treated surplus optimisation as liability-relative."}"#
        )
        XCTAssertEqual(diagnosis.feedbackMarkdown,
                       "**Why you missed it**\nYou treated surplus optimisation as liability-relative.")
    }

    /// A grade is not a diagnosis. Reading one as the other would show an
    /// empty card and still mark the question as explained.
    func testAReplyWithoutADiagnosisIsRejected() {
        XCTAssertThrowsError(try GradingResponseParser.parseDiagnosis(goldenJSON)) { error in
            XCTAssertEqual(error as? GradingResponseParser.ParserError, .invalidJSON)
        }
        XCTAssertThrowsError(try GradingResponseParser.parseDiagnosis("  ")) { error in
            XCTAssertEqual(error as? GradingResponseParser.ParserError, .empty)
        }
    }

    // MARK: - Error breakdown

    func testErrorBreakdownCountsRealErrorsMostFrequentFirst() {
        let rows = ProgressStats.errorBreakdown(rawTypes: [
            "wrong_input", "arithmetic", "wrong_input", "none", nil,
            "something_new", "Wrong Input", "concept",
        ])
        XCTAssertEqual(rows.map(\.type), [.wrongInput, .arithmetic, .concept])
        XCTAssertEqual(rows.map(\.count), [3, 1, 1],
                       "full credit, untagged and unknown categories are not errors")
    }

    func testErrorBreakdownIsEmptyUntilSomethingIsTagged() {
        XCTAssertTrue(ProgressStats.errorBreakdown(rawTypes: []).isEmpty)
        XCTAssertTrue(ProgressStats.errorBreakdown(rawTypes: [nil, "none", "NONE"]).isEmpty)
    }

    /// Level counts keep the enum's order, so the list does not reshuffle
    /// between launches the way a dictionary's iteration order would.
    func testErrorBreakdownBreaksTiesInAFixedOrder() {
        let expected: [GradingErrorType] = [.formulaRecall, .arithmetic, .incomplete]
        for _ in 0..<20 {
            let rows = ProgressStats.errorBreakdown(
                rawTypes: ["incomplete", "arithmetic", "formula_recall"].shuffled()
            )
            XCTAssertEqual(rows.map(\.type), expected)
        }
    }
}
