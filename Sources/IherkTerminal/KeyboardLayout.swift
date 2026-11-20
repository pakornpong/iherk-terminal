import AppKit
import Carbon.HIToolbox

/// Keeps the keyboard working whatever input source is active — both the
/// app's ⌘-shortcuts and the terminal's ⌃-sequences.
///
/// macOS matches menu key equivalents against the characters the *current*
/// keyboard layout produces. Under a non-Latin layout (Thai, Russian, Greek,
/// kana…) ⌘N arrives as ⌘ื and menu equivalents stop working.
///
/// Matching here is done on the **physical key** alone: the event's
/// characters are never consulted, only its `keyCode`, which is positional
/// and therefore identical under every layout. The key code is turned into
/// the character it would type on the user's Latin ("ASCII capable") layout
/// and compared against each menu item's `keyEquivalent` /
/// `keyEquivalentModifierMask`.
///
/// Handing a re-labelled event to `NSMenu.performKeyEquivalent(with:)`
/// instead does not work: AppKit's matcher ignores a synthesised event whose
/// characters are uppercase, and given the lowercase form it drops the ⇧ in
/// the flags — ⌘⇧D then fires "Split Right" (⌘D). Comparing the items
/// ourselves keeps ⇧-carrying bindings distinct while menu state
/// (enabled/disabled, custom bindings) still rules.
///
/// ⌃-sequences are the shell's business rather than the menu's, so those are
/// repaired by handing the event on re-labelled — see `latinisedForControl`.
enum LayoutAgnosticShortcuts {
    private static var monitor: Any?

    /// The modifiers a key equivalent can be built from. `modifierFlags`
    /// also carries device-dependent and caps-lock/fn bits, which never take
    /// part in matching.
    private static let relevantMask: NSEvent.ModifierFlags =
        [.command, .shift, .option, .control]

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if handle(event) { return nil }
            // SwiftTerm's `keyDown` is not `open`, so the control-key repair
            // is done by substituting the event the monitor hands back.
            return latinisedForControl(event) ?? event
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
        guard let plain = latinCharacter(for: event.keyCode, shifted: false) else { return false }
        let shifted = latinCharacter(for: event.keyCode, shifted: true) ?? plain

        let flags = event.modifierFlags.intersection(relevantMask)

        guard let menu = NSApp.mainMenu,
              let hit = locate(in: menu, plain: plain, shifted: shifted, flags: flags)
        else { return false }

        // Holding the combination down must not fire the item over and over,
        // but the keystroke still belongs to the menu rather than the shell.
        guard !event.isARepeat else { return true }

        hit.menu.performActionForItem(at: hit.index)
        return true
    }

    // MARK: Control keys

    /// A copy of `event` re-labelled with the character its physical key
    /// would produce on the Latin layout, or `nil` when the event needs no
    /// help.
    ///
    /// SwiftTerm turns ⌃-combinations into control bytes by inspecting the
    /// event's characters, and gives up on anything that is not a single
    /// ASCII byte (`applyControlToEventCharacters`). Under Thai the C key
    /// reports "แ" — three UTF-8 bytes — so ⌃C sent *nothing at all* to the
    /// shell and there was no way to interrupt a running command.
    private static func latinisedForControl(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags
        guard flags.contains(.control), !flags.contains(.command) else { return nil }

        // A layout that already types ASCII needs no translating; leaving
        // those events untouched keeps SwiftTerm's own handling authoritative.
        if let first = (event.charactersIgnoringModifiers ?? "").unicodeScalars.first,
           first.isASCII { return nil }

        // Arrow and other function keys report private-use scalars that are
        // not ASCII either, so the result has to be checked, not assumed.
        guard let latin = latinCharacter(for: event.keyCode, shifted: flags.contains(.shift)),
              latin.unicodeScalars.count == 1,
              let scalar = latin.unicodeScalars.first,
              scalar.isASCII
        else { return nil }


        return NSEvent.keyEvent(
            with: event.type,
            location: event.locationInWindow,
            modifierFlags: flags,
            timestamp: event.timestamp,
            windowNumber: event.windowNumber,
            context: nil,
            characters: latin,
            charactersIgnoringModifiers: latin,
            isARepeat: event.isARepeat,
            keyCode: event.keyCode
        )
    }

    // MARK: Menu matching

    /// The enabled menu item bound to this physical key with these modifiers.
    private static func locate(
        in menu: NSMenu,
        plain: String,
        shifted: String,
        flags: NSEvent.ModifierFlags
    ) -> (menu: NSMenu, index: Int)? {
        // What the user pressed, expressed the way menu items store it. The
        // second form covers equivalents typed on a shifted key — ⌘? lives in
        // the menu as "?" with ⇧ *absent* from its mask.
        var wanted: [(key: String, mask: NSEvent.ModifierFlags)] = [(plain, flags)]
        if flags.contains(.shift), shifted.lowercased() != plain.lowercased() {
            wanted.append((shifted, flags.subtracting(.shift)))
        }

        // Validation (enabled/disabled) is only up to date after `update()`.
        menu.update()

        for (index, item) in menu.items.enumerated() {
            if !item.keyEquivalent.isEmpty, item.isEnabled {
                var key = item.keyEquivalent
                var mask = item.keyEquivalentModifierMask.intersection(relevantMask)
                // An uppercase key equivalent carries its own ⇧.
                if key != key.lowercased() {
                    key = key.lowercased()
                    mask.insert(.shift)
                }
                for candidate in wanted
                where candidate.key.lowercased() == key && candidate.mask == mask {
                    return (menu, index)
                }
            }

            // The Services menu is populated by the system and can be slow to
            // validate; nothing in it is reachable by a key equivalent here.
            if let submenu = item.submenu, submenu !== NSApp.servicesMenu,
               let hit = locate(in: submenu, plain: plain, shifted: shifted, flags: flags) {
                return hit
            }
        }
        return nil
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
    /// for the key that produces `ื` under Thai, `?` for ⇧ plus the key that
    /// produces `ฃ`.
    private static func latinCharacter(for keyCode: UInt16, shifted: Bool) -> String? {
        guard let layout = asciiLayoutData else { return fallback(keyCode, shifted: shifted) }

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var count = 0
        // UCKeyTranslate wants the classic modifier word shifted down a byte;
        // `shiftKey` (1 << 9) therefore becomes 2.
        let modifiers = UInt32(shifted ? (shiftKey >> 8) : 0)
        let status = layout.withUnsafeBytes { raw -> OSStatus in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return OSStatus(-50)  // paramErr
            }
            return UCKeyTranslate(
                ptr,
                keyCode,
                UInt16(kUCKeyActionDown),
                modifiers,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                chars.count,
                &count,
                &chars
            )
        }
        guard status == noErr, count > 0 else { return fallback(keyCode, shifted: shifted) }

        let translated = String(utf16CodeUnits: chars, count: count)
        return translated.isEmpty ? fallback(keyCode, shifted: shifted) : translated
    }

    /// Used when the layout data can't be read (e.g. an input method with no
    /// ASCII-capable sibling). Virtual key codes are positional, so the US
    /// ANSI mapping is a safe approximation.
    private static func fallback(_ keyCode: UInt16, shifted: Bool) -> String? {
        guard let base = ansiFallback[keyCode] else { return nil }
        guard shifted else { return base }
        return ansiShifted[keyCode] ?? base.uppercased()
    }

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

    private static let ansiShifted: [UInt16: String] = [
        UInt16(kVK_ANSI_1): "!", UInt16(kVK_ANSI_2): "@", UInt16(kVK_ANSI_3): "#",
        UInt16(kVK_ANSI_4): "$", UInt16(kVK_ANSI_5): "%", UInt16(kVK_ANSI_6): "^",
        UInt16(kVK_ANSI_7): "&", UInt16(kVK_ANSI_8): "*", UInt16(kVK_ANSI_9): "(",
        UInt16(kVK_ANSI_0): ")",
        UInt16(kVK_ANSI_Minus): "_", UInt16(kVK_ANSI_Equal): "+",
        UInt16(kVK_ANSI_LeftBracket): "{", UInt16(kVK_ANSI_RightBracket): "}",
        UInt16(kVK_ANSI_Backslash): "|", UInt16(kVK_ANSI_Semicolon): ":",
        UInt16(kVK_ANSI_Quote): "\"", UInt16(kVK_ANSI_Comma): "<",
        UInt16(kVK_ANSI_Period): ">", UInt16(kVK_ANSI_Slash): "?",
        UInt16(kVK_ANSI_Grave): "~"
    ]
}
