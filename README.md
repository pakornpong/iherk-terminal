<div align="center">

# iherk-terminal

**A native macOS terminal for SSH and local shells.**
Tabs, splittable panes, snippets, and a layout that survives a relaunch.

`SwiftUI` · `SwiftTerm` · `/usr/bin/ssh` in a real PTY

![platform](https://img.shields.io/badge/platform-macOS%2014%2B-000000?style=flat-square)
![swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square)
![ui](https://img.shields.io/badge/UI-SwiftUI-0A84FF?style=flat-square)

<br>

<img src="docs/screenshot.png" alt="iherk-terminal — connection sidebar, session tab, and a local shell pane" width="820">

</div>

---

## Contents

- [What it is](#what-it-is)
- [Features](#features)
- [Keyboard](#keyboard)
- [Install](#install)
- [Why `/usr/bin/ssh`](#why-usrbinssh)
- [Accessibility access](#accessibility-access-ui-automation)
- [Where your data lives](#where-your-data-lives)
- [Project layout](#project-layout)
- [Troubleshooting](#troubleshooting)
- [Not yet](#not-yet)

---

## What it is

A terminal app built around a saved **connection list**. Each connection is
either an SSH target or a local shell; opening one gives you a tab, and every
tab is a tree of panes you can split, drag around, name, and save as a
reusable layout.

The emulator is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm). SSH is
the system `ssh` binary running inside a PTY via `LocalProcessTerminalView` —
not a reimplementation. See [below](#why-usrbinssh) for why that matters.

---

## Features

### Connections

| | |
|---|---|
| **Two kinds** | SSH (`/usr/bin/ssh`) or Local Shell (`$SHELL -il`) |
| **Identity file** | Optional `-i <path>` per connection; empty falls back to ssh's own lookup — agent, `~/.ssh/config`, `~/.ssh/id_*` |
| **Extra args** | Free-form, per connection — `-A -L 8080:localhost:80`, `-J jump.host`, anything ssh takes |
| **Startup command** | Newline-separated lines sent to the shell once it's up, as if typed |
| **Editing** | Right-click, double-click, toolbar, or swipe in the sidebar; duplicate makes a `(copy)` |

### Tabs and panes

- **Tabs** — one per opened connection. Rename them, reorder by dragging,
  duplicate, or close.
- **Splits** — split any pane right or down, nested arbitrarily deep, with
  draggable dividers that remember their ratio.
- **Drag to split** — drag a connection from the sidebar onto a pane and drop
  it near an edge; the hovered quadrant (left / right / top / bottom) becomes
  the new split. Drag a pane's header to move the pane itself.
- **Mixed tabs** — panes in one tab can point at different connections.
- **Per-pane startup command** — right-click a pane header ▸ *Set Startup
  Command…* overrides the connection's.
- **Saved layouts** — snapshot a tab's whole pane tree under a name and
  reopen it later; each reopen gets fresh sessions, so a template can be
  materialized side-by-side.
- **Restored on launch** — open tabs, splits, ratios and per-pane
  connections are written to disk and come back when you relaunch.

### Snippets

A side inspector (⌘⇧S) of saved commands. Pick one and it's typed into the
focused pane. Searchable, reorderable, nothing is auto-submitted.

### Terminal behavior

- PTY resize forwarded to the remote shell, `TERM=xterm-256color`, UTF-8 locale.
- **Drop files from Finder** onto a pane and their paths are typed at the
  prompt, shell-quoted and space-separated, with a trailing space — same as
  Terminal.app and iTerm2. Nothing runs until you press Return.
- Copy-to-clipboard and link opening via SwiftTerm's built-in handlers.
- **Closing a pane kills the whole tree.** An interactive `zsh -il` ignores
  `SIGTERM`, and the jobs it starts (`npm run dev`, `vite`, `nodemon`) sit in
  their own process groups, so they never saw it at all — dev servers used to
  survive their tab and keep holding ports. Teardown now finds every process
  on the session's pty *and* every descendant of the shell pid, sends `SIGHUP`,
  then `SIGKILL` to whatever is left. See `ProcessReaper.swift`.

---

## Keyboard

Shortcuts are editable in **Settings ▸ Shortcuts** (`cmd+shift+t` syntax;
modifiers `cmd`, `shift`, `opt`, `ctrl` plus a single character).

| Action | Default |
|---|---|
| New Connection | <kbd>⌘N</kbd> |
| Close Pane | <kbd>⌘W</kbd> |
| Split Right | <kbd>⌘D</kbd> |
| Split Down | <kbd>⌘⇧D</kbd> |
| Toggle Snippets | <kbd>⌘⇧S</kbd> |

### Non-Latin input sources work

macOS matches menu key equivalents against the characters the *current* layout
produces, so under Thai, Russian, Greek or kana, ⌘N arrives as ⌘ื and the menu
stops responding. Matching here is done on the **physical key** — the event's
`keyCode`, which is positional and identical under every layout — never on its
characters. Control sequences (⌃C, ⌃Z…) are put straight on the PTY from the
same path, so the shell keeps working too. No switching back to English.

See `KeyboardLayout.swift`.

---

## Install

### Build the `.app`

```bash
./build-app.sh
```

Builds release, assembles the bundle, generates the icon, ad-hoc signs it, and
installs to `/Applications/iherk-terminal.app`. Idempotent — re-run it after
any code change; a running copy is terminated first.

### Run unbundled, for development

```bash
swift run IherkTerminal
```

Quick, but macOS treats it as a helper process — no Dock polish, no signing.

### Tests

```bash
swift test
```

### Open in Xcode

```bash
open Package.swift
```

### Requirements

- macOS 14+
- Swift 5.9+
- Xcode 15+
- **Metal Toolchain** — on Xcode 26/27 it ships separately and SwiftTerm's
  shader won't compile without it. See [Troubleshooting](#troubleshooting).

---

## Why `/usr/bin/ssh`

Pure-Swift libraries either don't support RSA (`swift-nio-ssh`) or have
unstable interactive-shell APIs (`Citadel`). Wrapping the system binary gets
us, for free:

- Every key type OpenSSH supports — RSA, ed25519, ecdsa, `sk-*`.
- Encrypted keys — ssh prompts for the passphrase right inside the terminal.
- `ssh-agent`, `~/.ssh/config`, `known_hosts`, `IdentitiesOnly`, `ProxyJump`,
  port forwarding — all honored as-is.
- Kerberos / GSSAPI, U2F/FIDO keys, PKCS#11 tokens — inherited from the OS.
- Security fixes arrive with macOS updates, not with us.

---

## Accessibility access (UI automation)

A **Local Shell** pane can be opened to macOS accessibility so an automation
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

---

## Where your data lives

All under `~/Library/Application Support/iherk-terminal/`, plain JSON, written
atomically:

| File | Holds |
|---|---|
| `connections.json` | the saved connection list |
| `layout.json` | open tabs, pane trees, split ratios, per-pane connections |
| `layouts.json` | named saved layouts |
| `snippets.json` | saved commands |
| `shortcuts.json` | keyboard shortcut overrides |

No passwords or keys are stored — authentication is ssh's business, and
identity files are referenced by path only.

---

## Project layout

```
Sources/IherkTerminal/
├── IherkTerminalApp.swift        @main, menu commands, activation policy
├── ContentView.swift             sidebar + tab bar + detail, snippets inspector
├── Models.swift                  Connection, ConnectionKind
├── Pane.swift                    Pane tree, SessionTab, SavedLayout
├── PaneView.swift                recursive pane rendering, drag-to-split, headers
├── TabBar.swift                  tab pills, rename, reorder, context menu
├── TerminalHost.swift            SessionController — argv, env, PTY, file drops
├── DropAwareTerminalView.swift   LocalProcessTerminalView + AppKit drag/drop
├── ProcessReaper.swift           tears down the whole session process tree
├── KeyboardLayout.swift          layout-agnostic ⌘ and ⌃ matching
├── Shortcuts.swift               KeyBinding, ShortcutStore
├── SettingsView.swift            Shortcuts and Accessibility tabs
├── NewConnectionSheet.swift      ConnectionEditor, create and edit
├── SessionStore.swift            tabs, controllers, saved layouts, restore
├── ConnectionStore.swift         connections.json
├── Snippet.swift / SnippetStore.swift / SnippetsPanel.swift
└── Accessibility/
    ├── PaneAccessibility.swift          the gate: opt-in, local-only, secret detection
    ├── TerminalPaneAccessibility.swift  the AX attribute surface
    ├── AccessibilityScreenText.swift    visible-grid reader
    ├── AccessibilityDraftText.swift     draft-text sanitizer
    └── AccessibilityStore.swift         per-pane grants

Tests/IherkTerminalTests/        accessibility gate, surface, screen text, drafts
Tools/ax-probe.swift             external AXUIElement client for poking the surface
build-app.sh                     release build → .app bundle → /Applications
```

---

## Troubleshooting

**`cannot execute tool 'metal' due to missing Metal Toolchain`**

Xcode 26 and later no longer bundle the Metal compiler, and SwiftTerm ships a
`Shaders.metal`. Download it once:

```bash
xcodebuild -downloadComponent MetalToolchain
```

**Dev servers survive a closed tab** — they shouldn't; that's what
`ProcessReaper` is for. If you see one, note the shell and check whether it
`setsid`'d away from both the pty and the process tree.

**⌘-shortcuts dead under a non-Latin input source** — also shouldn't happen;
see `KeyboardLayout.swift`. Shortcuts match the physical key.

---

## Not yet

- Per-connection colors and font size.
