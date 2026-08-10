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

## Features

- Saved connection list with edit (right-click / double-click / toolbar / swipe).
- Optional identity file per connection (`-i <path>`); empty means ssh's default lookup — agent, `~/.ssh/config`, `~/.ssh/id_*`.
- Free-form extra ssh args per connection (e.g. `-A -L 8080:localhost:80`).
- Live terminal with PTY resize forwarded to the remote shell.
- Copy-to-clipboard and link opening via SwiftTerm's built-in handlers.
- `TERM=xterm-256color`, UTF-8 locale.

## Not yet

- Tabbed sessions in one window.
- Per-connection colors / font size.
- Reconnect / session persistence across app relaunches.
