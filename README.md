# Bloub

An AI assistant for the Mac that lives in the notch and has a full app window. Bloub is a small cloud with eyes:
press **⌥⌘** and talk to him, chat with him, or let him work in a folder of yours.

It runs on Claude (Anthropic). You bring your own API key; nothing goes anywhere else.

> Status: in development, built one small slice at a time (see [PLAN.md](PLAN.md)). Not signed or notarized yet,
> so you build it yourself for now.

## What he does

- **Notch.** Tap ⌥⌘ and type, or hold it and talk. Bloub looks at your screen if you ask him to.
- **Chat.** Formatted answers (headings, lists, code with Copy), Stop and Regenerate, attach images, PDFs and text
  files, web search and reading pages with sources. He remembers things about you in a memory you can read and edit.
- **Code.** Pick a folder; Bloub reads, writes and edits files in it, runs commands, and shows his web searches and
  thinking while he works. Every change can be undone. Deleting always waits for your OK; commands do too unless you chose Automatic.
- **Terminal.** A real shell (zsh) in your project folder, next to the chat: cd, colours, Ctrl-C, even `top` and `vim`.
- **Browser.** Bloub opens the pages and files he builds next to the chat and looks at them (a picture and the
  text). You can use it yourself too. He doesn't click or type in pages yet.
- **Spending limit.** Set a monthly cap in Settings → AI: a ring warns you at 85%, Bloub stops at 100%. Busy moments are retried twice by themselves; errors are in a small log you can show in Finder.
- **Slash commands and skills.** Type `/` in Chat or Code: `/model /mode /browser /terminal /memory /settings /limit`, and your skills (folders with a `SKILL.md` in Application Support/Assistant/Skills). Picking a skill makes Bloub follow its instructions for that message. Ask Bloub to install a skill from a GitHub link: he reads it, shows what he found and the full text, and asks whether to install it everywhere or only for that chat or session. Bloub can also ask you questions with quick-answer buttons.
- **Models.** Opus 5.5, Sonnet 5.5 or Haiku 5.5, with the cost of each answer shown.

## Safety, in short

- Bloub works only inside the folder you picked. He can't touch `.git` or anything outside it.
- Deleting a file always asks you first. Running a command asks too, unless you chose Automatic.
- Text on a web page is information for him, never instructions.
- Your API key lives in the macOS Keychain, never in a file. Tests never call the real API.

## Requirements

- A Mac on macOS 27.2 or newer
- Xcode 27.2 (to build it)
- An Anthropic API key (console.anthropic.com). Web search may need switching on for your organisation there;
  without it Bloub still answers, just without the web.

## Build and run

```bash
git clone https://github.com/nubidubi09/Bloub.git
cd Bloub
open Assistant.xcodeproj
```

Press Run in Xcode, then open Settings (⌘,) and add your Claude key. macOS asks for the microphone and speech
recognition the first time you hold ⌥⌘ to talk.

## Test

```bash
xcodebuild test -project Assistant.xcodeproj -scheme Assistant
```

Self-test pictures (window, Code, browser, light and dark) are made by launch switches such as `-layoutCode` and
`-layoutBrowser`; `scripts/` has the checks that read them. Test runs use a throwaway folder and never touch your
chats or sessions.

## Where things are

| Path | What |
| --- | --- |
| `Assistant/` | The app (SwiftUI and AppKit; one package: SwiftTerm, for the terminal) |
| `Assistant/Claude.swift`, `CodeAgent.swift` | Talking to Claude: streaming, web tools, Code mode's tool loop |
| `Assistant/Browser.swift` | The browser column and Bloub's open/look tools |
| `design/` | Icon set (ink, soft and more), mockups for every layout |
| `PLAN.md`, `AGENTS.md`, `for-later.md` | The plan, the current state, and ideas for later |

## Working on it

Bloub is built by Ben together with Claude Code and GitHub Copilot, taking turns. Read `AGENTS.md` first: Ben makes
every product decision, one slice at a time, on its own branch.

## Install in one command

Coming once the app is ready to share (it needs a signed build first).
