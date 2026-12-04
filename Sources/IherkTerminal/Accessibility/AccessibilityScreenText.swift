import Foundation

/// The visible grid of a terminal pane.
///
/// Deliberately narrow: row 0 is the top row *on screen* and there is no way
/// to ask for anything above it, so off-screen scrollback cannot leak through
/// the accessibility surface even by accident. Having it as a protocol also
/// means the text assembly below is exercised against synthetic grids in the
/// tests rather than against a live pty.
protocol TerminalScreenSource {
    var visibleRowCount: Int { get }
    /// Contents of one visible row, or nil if `index` is off the grid.
    func visibleRow(_ index: Int) -> String?
    /// Cursor position inside the visible grid, or nil when it is not on screen.
    var cursorPosition: (column: Int, row: Int)? { get }
}

enum AccessibilityScreenText {
    /// Visible rows, right-trimmed, with the blank rows below the last line of
    /// output dropped. A terminal grid is always `rows` tall; reporting the
    /// trailing padding as content would make every read look like it ends in
    /// a dozen empty lines.
    static func lines(from source: TerminalScreenSource) -> [String] {
        var rows: [String] = []
        rows.reserveCapacity(max(0, source.visibleRowCount))
        for index in 0..<max(0, source.visibleRowCount) {
            rows.append(trimmingTrailingWhitespace(source.visibleRow(index) ?? ""))
        }
        while let last = rows.last, last.isEmpty {
            rows.removeLast()
        }
        return rows
    }

    static func text(from source: TerminalScreenSource) -> String {
        lines(from: source).joined(separator: "\n")
    }

    /// UTF-16 offset of the cursor inside `text(from:)`. Clamped into the
    /// text: the cursor often sits on a row that was trimmed away, or past the
    /// last column of its row.
    static func caretOffset(in lines: [String], cursor: (column: Int, row: Int)?) -> Int {
        let total = totalLength(of: lines)
        guard let cursor, !lines.isEmpty else { return total }
        guard cursor.row >= 0, cursor.row < lines.count else { return total }

        var offset = 0
        for index in 0..<cursor.row {
            offset += lines[index].utf16.count + 1  // + the joining newline
        }
        offset += max(0, min(cursor.column, lines[cursor.row].utf16.count))
        return min(offset, total)
    }

    /// Zero-based index of the line containing a UTF-16 offset.
    static func lineIndex(forOffset offset: Int, in lines: [String]) -> Int {
        guard !lines.isEmpty else { return 0 }
        var remaining = max(0, offset)
        for (index, line) in lines.enumerated() {
            let span = line.utf16.count
            if remaining <= span { return index }
            remaining -= span + 1
        }
        return lines.count - 1
    }

    /// UTF-16 range a line occupies inside `text(from:)`, excluding its
    /// newline. `NSRange(location: NSNotFound, length: 0)` for a line that
    /// does not exist, which is what AppKit expects.
    static func range(forLine line: Int, in lines: [String]) -> NSRange {
        guard line >= 0, line < lines.count else {
            return NSRange(location: NSNotFound, length: 0)
        }
        var location = 0
        for index in 0..<line {
            location += lines[index].utf16.count + 1
        }
        return NSRange(location: location, length: lines[line].utf16.count)
    }

    static func totalLength(of lines: [String]) -> Int {
        guard !lines.isEmpty else { return 0 }
        return lines.reduce(0) { $0 + $1.utf16.count } + (lines.count - 1)
    }

    private static func trimmingTrailingWhitespace(_ line: String) -> String {
        var result = line
        while let last = result.unicodeScalars.last,
              last == " " || last == "\u{0}" || CharacterSet.whitespaces.contains(last) {
            result.unicodeScalars.removeLast()
        }
        return result
    }
}
