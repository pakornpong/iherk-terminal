import XCTest
@testable import IherkTerminal

/// Synthetic grid: a fixed-height terminal screen with no pty behind it.
private struct FixtureScreen: TerminalScreenSource {
    var rows: [String]
    var cursor: (column: Int, row: Int)?

    var visibleRowCount: Int { rows.count }
    func visibleRow(_ index: Int) -> String? {
        guard index >= 0, index < rows.count else { return nil }
        return rows[index]
    }
    var cursorPosition: (column: Int, row: Int)? { cursor }
}

final class AccessibilityScreenTextTests: XCTestCase {

    /// A real grid is always `rows` tall and padded with blanks. Reporting the
    /// padding would make every read look like it ends in a dozen empty lines.
    func testTrailingBlankRowsAreDropped() {
        let screen = FixtureScreen(rows: ["$ ls", "a.txt  b.txt", "$ ", "", "", ""], cursor: nil)
        XCTAssertEqual(AccessibilityScreenText.lines(from: screen), ["$ ls", "a.txt  b.txt", "$"])
    }

    func testInteriorBlankRowsAreKept() {
        let screen = FixtureScreen(rows: ["one", "", "two", ""], cursor: nil)
        XCTAssertEqual(AccessibilityScreenText.lines(from: screen), ["one", "", "two"])
    }

    func testRowsAreRightTrimmedIncludingCellPadding() {
        let screen = FixtureScreen(rows: ["$ echo hi   ", "hi\u{0}\u{0}"], cursor: nil)
        XCTAssertEqual(AccessibilityScreenText.lines(from: screen), ["$ echo hi", "hi"])
    }

    func testEmptyScreenProducesEmptyText() {
        let screen = FixtureScreen(rows: ["", "", ""], cursor: nil)
        XCTAssertEqual(AccessibilityScreenText.lines(from: screen), [])
        XCTAssertEqual(AccessibilityScreenText.text(from: screen), "")
        XCTAssertEqual(AccessibilityScreenText.totalLength(of: []), 0)
    }

    func testTextJoinsWithNewlines() {
        let screen = FixtureScreen(rows: ["one", "two", ""], cursor: nil)
        XCTAssertEqual(AccessibilityScreenText.text(from: screen), "one\ntwo")
    }

    func testTotalLengthMatchesTheJoinedText() {
        let screen = FixtureScreen(rows: ["สวัสดี", "world", ""], cursor: nil)
        let lines = AccessibilityScreenText.lines(from: screen)
        XCTAssertEqual(
            AccessibilityScreenText.totalLength(of: lines),
            (lines.joined(separator: "\n") as NSString).length
        )
    }

    func testCaretOffsetPointsAtTheCursorCell() {
        let lines = ["$ ls", "a.txt", "$ gi"]
        XCTAssertEqual(AccessibilityScreenText.caretOffset(in: lines, cursor: (column: 4, row: 2)), 15)
        XCTAssertEqual(AccessibilityScreenText.caretOffset(in: lines, cursor: (column: 0, row: 0)), 0)
    }

    /// The cursor routinely sits past the last written column, or on a row
    /// that was trimmed away. Neither may produce an out-of-range offset.
    func testCaretOffsetIsClamped() {
        let lines = ["$ ls", "a.txt"]
        let total = AccessibilityScreenText.totalLength(of: lines)
        XCTAssertEqual(AccessibilityScreenText.caretOffset(in: lines, cursor: (column: 99, row: 1)), total)
        XCTAssertEqual(AccessibilityScreenText.caretOffset(in: lines, cursor: (column: 0, row: 9)), total)
        XCTAssertEqual(AccessibilityScreenText.caretOffset(in: lines, cursor: nil), total)
        XCTAssertEqual(AccessibilityScreenText.caretOffset(in: [], cursor: (column: 0, row: 0)), 0)
    }

    func testLineIndexForOffsetWalksTheRows() {
        let lines = ["abc", "de", "fghi"]
        XCTAssertEqual(AccessibilityScreenText.lineIndex(forOffset: 0, in: lines), 0)
        XCTAssertEqual(AccessibilityScreenText.lineIndex(forOffset: 3, in: lines), 0)
        XCTAssertEqual(AccessibilityScreenText.lineIndex(forOffset: 4, in: lines), 1)
        XCTAssertEqual(AccessibilityScreenText.lineIndex(forOffset: 7, in: lines), 2)
        XCTAssertEqual(AccessibilityScreenText.lineIndex(forOffset: 999, in: lines), 2)
        XCTAssertEqual(AccessibilityScreenText.lineIndex(forOffset: -5, in: lines), 0)
    }

    func testRangeForLineMatchesTheJoinedText() {
        let lines = ["abc", "de", "fghi"]
        let value = lines.joined(separator: "\n") as NSString
        for (index, line) in lines.enumerated() {
            let range = AccessibilityScreenText.range(forLine: index, in: lines)
            XCTAssertEqual(value.substring(with: range), line)
        }
    }

    func testRangeForMissingLineIsNotFound() {
        let lines = ["abc"]
        XCTAssertEqual(AccessibilityScreenText.range(forLine: 7, in: lines).location, NSNotFound)
        XCTAssertEqual(AccessibilityScreenText.range(forLine: -1, in: lines).location, NSNotFound)
    }

    /// There is no way to ask this protocol for a row above the fold — which
    /// is the whole reason scrollback cannot leak through the surface.
    func testRowsOutsideTheVisibleGridAreUnreachable() {
        let screen = FixtureScreen(rows: ["visible"], cursor: nil)
        XCTAssertNil(screen.visibleRow(-1))
        XCTAssertNil(screen.visibleRow(1))
    }
}
