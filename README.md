# iherk-terminal

Native macOS SSH terminal app. SwiftUI + [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) for the emulator; SSH itself is `/usr/bin/ssh` running inside a PTY via `LocalProcessTerminalView`.

## Why /usr/bin/ssh

Pure-Swift libraries either don't support RSA (`swift-nio-ssh`) or have unstable interactive-shell APIs (`Citadel`). Wrapping the system `ssh` binary gets us, for free:

- Every key type OpenSSH supports (RSA, ed25519, ecdsa, sk-\*).
- Encrypted keys — ssh prompts for the passphrase inside the terminal.
- ssh-agent, `~/.ssh/config`, `known_hosts`, `IdentitiesOnly`, `ProxyJump`, port-forwarding — all honored as-is.
- Kerberos / GSSAPI, U2F/FIDO keys, PKCS#11 tokens — inherited from the OS.
- Security fixes ship with macOS updates, not with us.

## Requirements

- macOS 14+
- Xcode 15+ (Xcode 26 tested)
- Swift 5.9+

## Run

```bash
swift run IherkTerminal
```

Or open the package in Xcode:

```bash
open Package.swift
```

> `swift run` launches an unbundled process — the window works but macOS treats it as a helper (no dock icon polish, no code signing). For a proper `.app` bundle, create an Xcode project (File ▸ New ▸ Project ▸ macOS App) and add the sources from `Sources/IherkTerminal/` with the same SwiftTerm dependency.

## Layout

- `Sources/IherkTerminal/IherkTerminalApp.swift` — `@main`, activation policy, ⌘N menu item.
- `Sources/IherkTerminal/ContentView.swift` — split view: sidebar list + terminal detail.
- `Sources/IherkTerminal/NewConnectionSheet.swift` — `ConnectionEditor` used for both create and edit.
- `Sources/IherkTerminal/TerminalHost.swift` — `NSViewRepresentable` wrapping `LocalProcessTerminalView`; builds the `ssh` argv.
- `Sources/IherkTerminal/ConnectionStore.swift` — persists `~/Library/Application Support/iherk-terminal/connections.json`.
- `Sources/IherkTerminal/Models.swift` — `Connection` value type.
- `Sources/IherkTerminal/Accessibility/` — the opt-in macOS accessibility surface: gate, draft-text sanitizer, visible-screen reader, per-pane grants.

## Features

- Saved connection list with edit (right-click / double-click / toolbar / swipe).
- Optional identity file per connection (`-i <path>`); empty means ssh's default lookup — agent, `~/.ssh/config`, `~/.ssh/id_*`.
- Free-form extra ssh args per connection (e.g. `-A -L 8080:localhost:80`).
- Live terminal with PTY resize forwarded to the remote shell.
- Copy-to-clipboard and link opening via SwiftTerm's built-in handlers.
- `TERM=xterm-256color`, UTF-8 locale.

## Accessibility access (UI automation)

A Local Shell pane can be opened to macOS accessibility so an automation
client — Dot, Claude, Antigravity, VoiceOver, a one-off AppleScript — can see
what the pane shows and put draft text at its prompt. There is no socket, no
RPC and no vendor SDK: the pane simply starts answering the standard
`AXTextArea` attributes, so whatever the user has already granted
Accessibility to in System Settings can reach it, and nothing else.

Turn it on per pane: right-click a pane header ▸ **Allow Accessibility
Access**. A badge appears in the header while it is on, and Settings ▸
Accessibility lists every exposed pane with a way to take it back.

What a client sees on an exposed pane:

| Attribute | Meaning |
|---|---|
| `AXRole` | `AXTextArea`, with `AXRoleDescription` "local shell terminal pane" |
| `AXIdentifier` | `com.iherk.terminal.local-pane.<pane uuid>` — stable, how you find a pane |
| `AXFocused` | whether this is the focused pane; the app's `AXFocusedUIElement` resolves to it |
| `AXValue` | the text currently on screen, right-trimmed, blank tail rows dropped |
| `AXSelectedText` | **settable** — inserts draft text at the prompt |

The boundaries, all enforced in `Sources/IherkTerminal/Accessibility/`:

- **Off by default**, per pane. No grant, no exposure.
- **Local shells only.** An SSH pane cannot be turned on.
- **Visible text only.** Reads go through the visible grid; scrollback above
  the fold is not reachable.
- **Nothing is ever submitted.** Writing `AXSelectedText` types the text at the
  prompt and stops. A trailing newline is dropped; any other control character
  — interior newline, ESC, tab, backspace — fails the whole call. The user
  presses Return.
- **Secrets shut the surface.** A `getpass(3)`-style prompt (canonical input,
  echo off — `sudo`, ssh passphrases, `read -s`) and system-wide secure event
  input both make the pane unreadable and unwritable while they last.
- **Full-screen programs refuse drafts.** On the alternate screen (vim, less,
  htop) characters would be that program's commands, so reads continue and
  writes stop.
- Snippets, saved connections and identity files are not part of this surface.

To check the surface from outside the app:

```bash
swift Tools/ax-probe.swift            # list exposed panes
swift Tools/ax-probe.swift --read     # print the focused pane's screen
swift Tools/ax-probe.swift --draft 'git status'
```

`ax-probe` is a plain `AXUIElement` client — it needs Accessibility permission
for *itself* (the terminal you run it from), not for iherk-terminal.

## Not yet

- Tabbed sessions in one window.
- Per-connection colors / font size.
- Reconnect / session persistence across app relaunches.
