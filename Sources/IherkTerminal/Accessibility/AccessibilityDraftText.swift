import Foundation

/// Turns whatever a client hands us into text that can only ever sit at the
/// prompt as a draft.
///
/// The rule the whole feature rests on: **nothing this function returns can
/// submit a command.** A newline would, so no newline survives. An escape or
/// a C1 byte would drive the emulator rather than type into it, a tab would
/// fire shell completion, and a backspace would eat whatever the user had
/// already typed — so those are refused too.
///
/// Control characters are *refused*, not stripped, with one exception: a
/// single trailing newline, which is how most clients terminate a line of
/// text and carries no intent beyond "that's the end". Stripping anything
/// else would hand the shell a command the client never wrote, which is worse
/// than failing the call.
enum AccessibilityDraftText {
    /// Long enough for any realistic command line, short enough that a
    /// runaway client cannot paste a file into the shell.
    static let maxLength = 2_000

    enum Rejection: String, Error, Equatable {
        /// Nothing left to insert.
        case empty
        /// Over `maxLength` characters.
        case tooLong
        /// Contained a character that could submit, escape, or edit.
        case controlCharacters
    }

    static func sanitize(_ raw: String) -> Result<String, Rejection> {
        // Scalar-wise, not character-wise: Swift reads CRLF as a single
        // `Character`, so trimming by `Character` would drop one byte of the
        // pair and leave the other behind to be refused below.
        var scalars = Array(raw.unicodeScalars)
        if scalars.last == "\n" {
            scalars.removeLast()
            if scalars.last == "\r" { scalars.removeLast() }
        } else if scalars.last == "\r" {
            scalars.removeLast()
        }
        let text = String(String.UnicodeScalarView(scalars))

        guard text.count <= maxLength else { return .failure(.tooLong) }
        guard !text.unicodeScalars.contains(where: isDisallowed) else {
            return .failure(.controlCharacters)
        }
        guard !text.isEmpty else { return .failure(.empty) }
        return .success(text)
    }

    /// C0 controls, DEL, the C1 range, and the Unicode line/paragraph
    /// separators — everything a terminal or a shell would read as something
    /// other than a printable character.
    private static func isDisallowed(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x1F, 0x7F, 0x80...0x9F, 0x2028, 0x2029:
            return true
        default:
            return false
        }
    }
}
