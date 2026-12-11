import XCTest
import AppKit
@testable import IherkTerminal

/// Thai writes vowel signs and tone marks as separate scalars that stack on
/// the consonant before them, so one terminal cell can hold several scalars.
/// Reading a cell back has to return the whole cluster: the older path handed
/// out one scalar per cell and dropped everything it could not fit, which
/// turned "สวัสดี" into "ส ส ".
@MainActor
final class ThaiClusterTests: XCTestCase {

    private func screenText(after input: String) -> String {
        let view = DropAwareTerminalView(frame: NSRect(x: 0, y: 0, width: 900, height: 400))
        view.feed(text: input)
        return AccessibilityScreenText.text(from: view.paneAccessibilityScreen())
    }

    func testConsonantKeepsItsVowelSign() {
        // ส ว+ั ส ด+ี — six cells, nine scalars.
        XCTAssertEqual(screenText(after: "สวัสดี"), "สวัสดี")
    }

    func testToneMarkAndVowelOnTheSameConsonant() {
        // น ้+ ำ — a tone mark and a vowel on one base.
        XCTAssertEqual(screenText(after: "น้ำ"), "น้ำ")
    }

    func testFullSentenceSurvivesTheRoundTrip() {
        XCTAssertEqual(screenText(after: "สวัสดีฉันเอจปัญหา"), "สวัสดีฉันเอจปัญหา")
    }

    func testAsciiIsUnchanged() {
        XCTAssertEqual(screenText(after: "hello world"), "hello world")
    }
}
