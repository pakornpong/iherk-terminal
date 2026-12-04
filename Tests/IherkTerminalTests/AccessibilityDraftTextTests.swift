import XCTest
@testable import IherkTerminal

/// The sanitizer is the only thing standing between an automation client and
/// a running command, so it is tested as a refusal list rather than a
/// happy path.
final class AccessibilityDraftTextTests: XCTestCase {

    private func accepted(_ raw: String) -> String? {
        try? AccessibilityDraftText.sanitize(raw).get()
    }

    private func rejection(_ raw: String) -> AccessibilityDraftText.Rejection? {
        if case .failure(let rejection) = AccessibilityDraftText.sanitize(raw) { return rejection }
        return nil
    }

    func testOrdinaryCommandTextPassesThroughUnchanged() {
        XCTAssertEqual(accepted("git status --short"), "git status --short")
    }

    func testNonLatinTextIsNotMangled() {
        XCTAssertEqual(accepted("echo 'สวัสดี โลก'"), "echo 'สวัสดี โลก'")
        XCTAssertEqual(accepted("echo 🫠"), "echo 🫠")
    }

    /// A trailing newline is how most clients end a line of text. It is the
    /// one control character that is dropped rather than refused — and
    /// dropping it is precisely what keeps the command from being submitted.
    func testTrailingNewlineIsStrippedNotSubmitted() {
        XCTAssertEqual(accepted("ls -la\n"), "ls -la")
        XCTAssertEqual(accepted("ls -la\r\n"), "ls -la")
        XCTAssertEqual(accepted("ls -la\r"), "ls -la")
    }

    func testOnlyOneTrailingNewlineIsForgiven() {
        XCTAssertEqual(rejection("ls -la\n\n"), .controlCharacters)
    }

    func testInteriorNewlineIsRefusedRatherThanStripped() {
        XCTAssertEqual(rejection("echo one\necho two"), .controlCharacters)
        XCTAssertEqual(rejection("echo one\recho two"), .controlCharacters)
    }

    func testEscapeAndC1BytesAreRefused() {
        XCTAssertEqual(rejection("\u{1B}[31mred"), .controlCharacters)
        XCTAssertEqual(rejection("before\u{9B}after"), .controlCharacters)
    }

    func testTabAndBackspaceAreRefused() {
        XCTAssertEqual(rejection("git check\tout"), .controlCharacters)
        XCTAssertEqual(rejection("oops\u{08}"), .controlCharacters)
        XCTAssertEqual(rejection("oops\u{7F}"), .controlCharacters)
    }

    func testUnicodeLineSeparatorsAreRefused() {
        XCTAssertEqual(rejection("a\u{2028}b"), .controlCharacters)
        XCTAssertEqual(rejection("a\u{2029}b"), .controlCharacters)
    }

    func testNulIsRefused() {
        XCTAssertEqual(rejection("a\u{0}b"), .controlCharacters)
    }

    func testEmptyAndNewlineOnlyInputsAreRefused() {
        XCTAssertEqual(rejection(""), .empty)
        XCTAssertEqual(rejection("\n"), .empty)
        XCTAssertEqual(rejection("\r\n"), .empty)
    }

    func testLengthCapIsEnforcedAfterTheTrailingNewlineIsDropped() {
        let atCap = String(repeating: "x", count: AccessibilityDraftText.maxLength)
        XCTAssertEqual(accepted(atCap), atCap)
        XCTAssertEqual(accepted(atCap + "\n"), atCap)
        XCTAssertEqual(rejection(atCap + "x"), .tooLong)
    }

    /// Whitespace is ordinary content — a draft may legitimately end in a
    /// space, and trimming it would change the command.
    func testTrailingSpaceSurvives() {
        XCTAssertEqual(accepted("cd "), "cd ")
    }
}
