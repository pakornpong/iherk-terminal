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
/// ⌃-sequences are the shell's business rather than the menu's, and the
/// terminal view puts those on the pty itself — see `controlBytes(for:)`.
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
            handle(event) ? nil : event
        }
        NotificationCenter.default.addObserver(
            forName: NSTextInputContext.keyboardSelectionDidChangeNotification,
            object: nil,
            queue: .main
        ) { _ in cachedLayout = nil }
    }

    /// Returns `true` when the event was consumed here — by a menu item, or
    /// by the focused pane's pty for a ⌃-combination.
    private static func handle(_ event: NSEvent) -> Bool {
        if deliverControlSequence(event) { return true }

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

    /// Put a ⌃-combination's byte on the focused pane's pty.
    ///
    /// This monitor sees the key before AppKit offers it to the view
    /// hierarchy as a key equivalent, and that pass used to swallow
    /// ⌃-combinations before `keyDown` ever ran. Only the case a non-Latin
    /// layout breaks is taken over — see `controlBytes(for:)`; everything
    /// else is left to SwiftTerm.
    ///
    /// Lives here rather than in `DropAwareTerminalView` because SwiftTerm
    /// declares `performKeyEquivalent(with:)` `public` rather than `open`,
    /// so a subclass cannot override it.
    private static func deliverControlSequence(_ event: NSEvent) -> Bool {
        guard let bytes = controlBytes(for: event),
              let pane = focusedPane()
        else { return false }
        pane.send(bytes)
        return true
    }

    /// The terminal pane holding the keyboard, if any. The first responder is
    /// the pane's view itself or something inside it, so the search walks up.
    private static func focusedPane() -> DropAwareTerminalView? {
        guard let responder = NSApp.keyWindow?.firstResponder else { return nil }
        if let pane = responder as? DropAwareTerminalView { return pane }
        var node = (responder as? NSView)?.superview
        while let current = node {
            if let pane = current as? DropAwareTerminalView { return pane }
            node = current.superview
        }
        return nil
    }

    /// The byte a ⌃-combination should put on the pty, worked out from the
    /// **physical** key, or `nil` to leave the event to SwiftTerm.
    ///
    /// SwiftTerm builds control bytes from the event's characters and gives
    /// up on anything that is not a single ASCII byte
    /// (`applyControlToEventCharacters`). Under Thai the C key reports "แ" —
    /// three UTF-8 bytes — so ⌃C put *nothing* on the pty and a running
    /// command could not be interrupted.
    ///
    /// Only that broken case is taken over. A layout that types ASCII is left
    /// alone so SwiftTerm keeps owning ⌃-arrows, the kitty keyboard protocol
    /// and everything else it handles.
    static func controlBytes(for event: NSEvent) -> [UInt8]? {
        let flags = event.modifierFlags
        guard flags.contains(.control),
              !flags.contains(.command),
              !flags.contains(.option)
        else { return nil }

        guard let typed = (event.charactersIgnoringModifiers ?? "").unicodeScalars.first,
              !typed.isASCII
        else { return nil }
        // Arrows and function keys report private-use scalars, which are not
        // ASCII either; those are SwiftTerm's.
        guard !(0xF700...0xF8FF).contains(typed.value) else { return nil }

        guard let latin = latinCharacter(for: event.keyCode, shifted: flags.contains(.shift)),
              let byte = controlByte(for: latin)
        else { return nil }
        return [byte]
    }

    /// SwiftTerm's own mapping, driven by the physical key rather than by
    /// whatever the active layout happened to type.
    private static func controlByte(for latin: String) -> UInt8? {
        guard latin.unicodeScalars.count == 1,
              let scalar = latin.unicodeScalars.first,
              scalar.isASCII
        else { return nil }

        switch Character(scalar) {
        case let c where ("A"..."Z").contains(c): return c.asciiValue! - 0x40
        case let c where ("a"..."z").contains(c): return c.asciiValue! - 0x60
        case "\\": return 0x1c
        case "_":  return 0x1f
        case "]":  return 0x1d
        case "[":  return 0x1b
        case "^", "6": return 0x1e
        case " ":  return 0
        default:   return nil
        }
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
