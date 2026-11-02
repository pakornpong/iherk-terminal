import AppKit
import Carbon.HIToolbox

/// Makes the app's ⌘-shortcuts fire whatever input source is active.
///
/// macOS matches menu key equivalents against the characters the *current*
/// keyboard layout produces. Under a non-Latin layout (Thai, Russian, Greek,
/// kana…) ⌘N arrives as ⌘ห and every menu equivalent silently stops working.
/// This monitor spots such an event, re-labels it with the character the same
/// physical key would produce on the user's Latin ("ASCII capable") layout and
/// re-offers it to the menu — so bindings still hit while menu state
/// (enabled/disabled, highlighting, custom bindings) keeps behaving normally.
enum LayoutAgnosticShortcuts {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event) ? nil : event
        }
        NotificationCenter.default.addObserver(
            forName: NSTextInputContext.keyboardSelectionDidChangeNotification,
            object: nil,
            queue: .main
        ) { _ in cachedLayout = nil }
    }

    /// Returns `true` when the event was consumed by a menu item.
    private static func handle(_ event: NSEvent) -> Bool {
        // Only ⌘-based equivalents: bare ⌃-combinations belong to the shell
        // and unmodified keys are ordinary typing.
        guard event.modifierFlags.contains(.command) else { return false }
        guard let latin = latinCharacter(for: event.keyCode) else { return false }

        // A Latin layout is already active — leave AppKit's normal path alone.
        let typed = (event.charactersIgnoringModifiers ?? "").lowercased()
        guard typed != latin else { return false }

        // AppKit reports the shifted form for shift-carrying equivalents, and
        // NSMenu's matching relies on that, so mirror it here.
        let replacement = event.modifierFlags.contains(.shift) ? latin.uppercased() : latin
        guard let translated = NSEvent.keyEvent(
            with: .keyDown,
            location: event.locationInWindow,
            modifierFlags: event.modifierFlags,
            timestamp: event.timestamp,
            windowNumber: event.windowNumber,
            context: nil,
            characters: replacement,
            charactersIgnoringModifiers: replacement,
            isARepeat: event.isARepeat,
            keyCode: event.keyCode
        ) else { return false }

        return NSApp.mainMenu?.performKeyEquivalent(with: translated) ?? false
    }

    // MARK: Physical key → Latin character

    private static var cachedLayout: Data??

    /// `kTISPropertyUnicodeKeyLayoutData` of the current ASCII-capable layout.
    /// Cached because resolving it on every keystroke is needless work; the
    /// cache is dropped whenever the selected input source changes.
    private static var asciiLayoutData: Data? {
        if let cached = cachedLayout { return cached }
        var data: Data?
        if let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
           let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        }
        cachedLayout = data
        return data
    }

    /// The character the given physical key types on the Latin layout — `n`
    /// for the key that produces `ห` under Thai.
    private static func latinCharacter(for keyCode: UInt16) -> String? {
        guard let layout = asciiLayoutData else { return ansiFallback[keyCode] }

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var count = 0
        let status = layout.withUnsafeBytes { raw -> OSStatus in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return OSStatus(-50)  // paramErr
            }
            return UCKeyTranslate(
                ptr,
                keyCode,
                UInt16(kUCKeyActionDown),
                0,  // no modifiers: we want the plain, unshifted character
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                chars.count,
                &count,
                &chars
            )
        }
        guard status == noErr, count > 0 else { return ansiFallback[keyCode] }

        let translated = String(utf16CodeUnits: chars, count: count).lowercased()
        return translated.isEmpty ? ansiFallback[keyCode] : translated
    }

    /// Used when the layout data can't be read (e.g. an input method with no
    /// ASCII-capable sibling). Virtual key codes are positional, so the US
    /// ANSI mapping is a safe approximation.
    private static let ansiFallback: [UInt16: String] = [
        UInt16(kVK_ANSI_A): "a", UInt16(kVK_ANSI_B): "b", UInt16(kVK_ANSI_C): "c",
        UInt16(kVK_ANSI_D): "d", UInt16(kVK_ANSI_E): "e", UInt16(kVK_ANSI_F): "f",
        UInt16(kVK_ANSI_G): "g", UInt16(kVK_ANSI_H): "h", UInt16(kVK_ANSI_I): "i",
        UInt16(kVK_ANSI_J): "j", UInt16(kVK_ANSI_K): "k", UInt16(kVK_ANSI_L): "l",
        UInt16(kVK_ANSI_M): "m", UInt16(kVK_ANSI_N): "n", UInt16(kVK_ANSI_O): "o",
        UInt16(kVK_ANSI_P): "p", UInt16(kVK_ANSI_Q): "q", UInt16(kVK_ANSI_R): "r",
        UInt16(kVK_ANSI_S): "s", UInt16(kVK_ANSI_T): "t", UInt16(kVK_ANSI_U): "u",
        UInt16(kVK_ANSI_V): "v", UInt16(kVK_ANSI_W): "w", UInt16(kVK_ANSI_X): "x",
        UInt16(kVK_ANSI_Y): "y", UInt16(kVK_ANSI_Z): "z",
        UInt16(kVK_ANSI_0): "0", UInt16(kVK_ANSI_1): "1", UInt16(kVK_ANSI_2): "2",
        UInt16(kVK_ANSI_3): "3", UInt16(kVK_ANSI_4): "4", UInt16(kVK_ANSI_5): "5",
        UInt16(kVK_ANSI_6): "6", UInt16(kVK_ANSI_7): "7", UInt16(kVK_ANSI_8): "8",
        UInt16(kVK_ANSI_9): "9",
        UInt16(kVK_ANSI_Minus): "-", UInt16(kVK_ANSI_Equal): "=",
        UInt16(kVK_ANSI_LeftBracket): "[", UInt16(kVK_ANSI_RightBracket): "]",
        UInt16(kVK_ANSI_Backslash): "\\", UInt16(kVK_ANSI_Semicolon): ";",
        UInt16(kVK_ANSI_Quote): "'", UInt16(kVK_ANSI_Comma): ",",
        UInt16(kVK_ANSI_Period): ".", UInt16(kVK_ANSI_Slash): "/",
        UInt16(kVK_ANSI_Grave): "`"
    ]
}
