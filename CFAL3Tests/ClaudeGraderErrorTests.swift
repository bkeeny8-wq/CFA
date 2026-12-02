import XCTest
@testable import CFAL3

final class ClaudeGraderErrorTests: XCTestCase {
    func testParsesAnthropicErrorBody() {
        let body = #"{"type":"error","error":{"type":"authentication_error","#
                 + #""message":"invalid x-api-key"}}"#
        XCTAssertEqual(ClaudeGrader.parseAPIErrorMessage(body), "invalid x-api-key")
    }

    func testUnparseableBodyReturnsNil() {
        XCTAssertNil(ClaudeGrader.parseAPIErrorMessage("<html>502</html>"))
    }

    func testStatusSpecificMessages() {
        XCTAssertTrue(ClaudeGraderError.apiError(status: 404, message: nil)
            .errorDescription!.contains("model"))
        XCTAssertTrue(ClaudeGraderError.apiError(status: 429, message: nil)
            .errorDescription!.contains("Rate limited"))
    }

    /// These strings reach shipped users, so they must say what happened and
    /// what to do — never name a source file, and never consist solely of a
    /// raw API message the user has no way to act on.
    func testMessagesAreUserFacing() {
        for status in [400, 401, 403, 404, 418, 429, 500] {
            let text = ClaudeGraderError
                .apiError(status: status, message: "internal: token_gate_denied")
                .errorDescription ?? ""
            XCTAssertFalse(text.isEmpty, "status \(status)")
            XCTAssertFalse(text.contains("GraderConfig"),
                           "status \(status) names a source file the user cannot open")
            XCTAssertNotEqual(text, "internal: token_gate_denied",
                              "status \(status) is only the raw API message")
        }

        // An unrecognised status still tells the user what to try, and keeps
        // the API's own text as trailing context.
        let fallback = ClaudeGraderError
            .apiError(status: 418, message: "teapot").errorDescription ?? ""
        XCTAssertTrue(fallback.contains("418"))
        XCTAssertTrue(fallback.contains("teapot"))
    }

    func testSelectedModelPersistsAndDefaults() {
        UserDefaults.standard.removeObject(forKey: "graderModel")
        let grader = ClaudeGrader()
        XCTAssertEqual(grader.selectedModel, .fable)
        grader.selectedModel = .haiku
        XCTAssertEqual(UserDefaults.standard.string(forKey: "graderModel"),
                       GraderModel.haiku.rawValue)
        XCTAssertEqual(ClaudeGrader().selectedModel, .haiku)
        UserDefaults.standard.removeObject(forKey: "graderModel")
    }

    func testRetryEligibleStatuses() {
        for s in [429, 500, 529] { XCTAssertTrue(ClaudeGrader.isRetryable(status: s)) }
        for s in [400, 401, 404] { XCTAssertFalse(ClaudeGrader.isRetryable(status: s)) }
    }

    // MARK: - Miss diagnosis routing

    /// The proxy caches everything up to the question marker, so the message
    /// has to open the same way the essay message does or the vignette is
    /// paid for in full on every miss in a case.
    func testDiagnosisMessageOpensWithTheCacheableVignette() {
        let message = ClaudeGrader.diagnosisMessage(
            vignette: "  Li manages a fund.  ",
            stem: "Calculate the target rate.",
            options: ["B": "5.5%", "A": "3.5%", "C": "1.5%"],
            correctOption: "A",
            correctRationale: "Halve both gaps.",
            chosenOption: "B",
            chosenRationale: "Adds the gap in full.",
            needsCalculator: true
        )
        XCTAssertTrue(message.hasPrefix("CASE VIGNETTE:\nLi manages a fund.\n\nQUESTION:\nCalculate the target rate."))
        XCTAssertTrue(message.contains("OPTIONS:\nA. 3.5%\nB. 5.5%\nC. 1.5%\n"),
                      "options must come out in key order, not dictionary order")
        XCTAssertTrue(message.contains("KEYED ANSWER: A"))
        XCTAssertTrue(message.contains("THE CANDIDATE CHOSE: B"))
        XCTAssertTrue(message.contains("INVOLVES A CALCULATION"))
    }

    func testADrillWithNoVignetteStartsAtTheQuestion() {
        let message = ClaudeGrader.diagnosisMessage(
            vignette: "   ",
            stem: "Which is true?",
            options: ["A": "x", "B": "y", "C": "z"],
            correctOption: "C",
            correctRationale: "",
            chosenOption: "A",
            chosenRationale: "",
            needsCalculator: false
        )
        XCTAssertTrue(message.hasPrefix("QUESTION:\nWhich is true?"))
        XCTAssertFalse(message.contains("CASE VIGNETTE"))
        XCTAssertTrue(message.contains("IS CONCEPTUAL"))
    }

    /// Fall back only when the quick model is the problem. A second request
    /// after a rejected token or a rate limit fails the same way and doubles
    /// the wait.
    func testQuickRouteFallsBackOnlyWhenTheModelIsTheProblem() {
        func fallsBack(_ status: Int) -> Bool {
            ClaudeGrader.shouldFallBackFromQuickRoute(
                ClaudeGraderError.apiError(status: status, message: nil)
            )
        }
        XCTAssertTrue(fallsBack(400), "an older proxy refuses a model it does not list")
        XCTAssertTrue(fallsBack(404), "an account without the model")
        XCTAssertFalse(fallsBack(401))
        XCTAssertFalse(fallsBack(429))
        XCTAssertFalse(fallsBack(529))
        XCTAssertTrue(ClaudeGrader.shouldFallBackFromQuickRoute(
            GradingResponseParser.ParserError.invalidJSON
        ))
        XCTAssertFalse(ClaudeGrader.shouldFallBackFromQuickRoute(ClaudeGraderError.notConfigured))
        XCTAssertFalse(ClaudeGrader.shouldFallBackFromQuickRoute(URLError(.notConnectedToInternet)))
    }
}
