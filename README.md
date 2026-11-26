# Bloub

An AI assistant for the Mac. He lives in the notch and has a full app window with a chat and a coding mode.
Bloub is a small cloud with eyes, written in Swift, and runs on Claude with your own API key.

![A chat with Bloub](docs/images/chat.jpg)

> **Early project, use it at your own risk.** Expect faults. The code has **not been security audited** and is not
> guaranteed to be secure: read [Its limits](#safety) before you give it a folder or a key. It is not signed by
> Apple, so it builds on your own Mac, and it needs a very new macOS (see [Requirements](#requirements)).

## Install

```bash
brew install --HEAD nubidubi09/bloub/bloub
```

Homebrew downloads the code and builds the app on your Mac, which takes a few minutes. Then:

```bash
bloub
```

Open **Settings** (⌘,) → **AI** and paste your [Claude API key](https://platform.claude.com/settings/keys). It is
stored in your Mac's Keychain.

| | |
| --- | --- |
| Update | `brew upgrade --fetch-HEAD bloub` |
| Uninstall | `brew uninstall bloub` |
| Your data | `~/Library/Application Support/Assistant` (delete it to start over; the key is the Keychain item `com.notchassistant.Assistant`) |

### Requirements

- macOS 27.2 or newer
- Xcode 27.2 (the full app), with up-to-date Command Line Tools
- [Homebrew](https://brew.sh)
- A Claude API key. You pay Anthropic for what you use; Bloub shows the cost of each answer and can stop at a monthly
  limit you set.

## What he does

### In the notch

Tap **⌥⌘** and type, or hold it and talk: the notch stretches to both sides, with bars that move with your voice
and dots while he thinks. Each question you ask there goes with a picture of your screen, so you can ask about what
you see. macOS asks for permission the first time: Input Monitoring (the shortcut), Microphone and Speech Recognition
(talking), and Screen Recording (looking at your screen).

**Your latest chats** are at the left edge of the screen. Touch the edge, click the small handle, and pick a chat to
see its last answer in the notch and reply. You can search all your chats there, or lock the list so it stays open.

### Chat

Formatted answers with copyable code, Stop and Regenerate, images, PDFs and text files, web search with sources,
a memory you can read and edit, search through your history, and **Send now** to cut in while he is answering.

![A chat in light mode](docs/images/chat-light.jpg)

### Code

Pick a folder. Bloub reads and edits files in it, runs commands, and uses a real terminal and a browser next to the
chat. Changes he makes with his file tools can be undone (what commands do cannot). Choose how much he asks first: **Plan first**, **Ask first** or **Automatic**.

**Subagents** take on one separate task each. The **Running tasks** panel shows what each was asked to do, and
**Send now** passes him a message at his next step.

![A subagent at work](docs/images/running-tasks.jpg)

**Sub-sessions** are sessions of their own for a separate piece of work. Bloub proposes one, you edit what it will
know, pick its folder and press Start. Its report comes back to the first session.

![Starting a sub-session](docs/images/sub-propose.jpg)

![A sub-session reporting back](docs/images/sub-report.jpg)

### Memory and settings

![What Bloub remembers](docs/images/memory.jpg)

![Model, spending limit and key](docs/images/settings.jpg)

Also: slash commands (type `/`), skills you can install from a GitHub link after reading them, and a choice of
Opus 5.5, Sonnet 5.5 or Haiku 5.5.

### Other providers (untested)

In **Settings → AI** you can add **OpenAI**, **Google Gemini**, **Kimi** or **your own address** (any service with
the OpenAI chat format, including a model on your Mac), type your models and their prices, and pick them in Chat and
Code.

**This has never been tried against the real services**, only against stand-ins in the tests. It may fail or behave
differently, especially with files and commands in Code. Web search, page reading and shown thinking work with Claude
only, PDFs reach other models as text, and a model without a price does not count toward your monthly limit.

## Safety

What the app enforces:

- Bloub's file tools work only inside the folder you picked, never in `.git`.
- Deleting a file always asks. In Automatic, commands that delete or throw away work still ask.
- In his browser, clicks and typing ask first (except scrolling and plain links on the same site), and he never types
  passwords or card numbers. A web address that carries data asks first.
- Text on web pages and in reports is treated as information, not as instructions.
- Starting a subagent or a sub-session always needs your OK.

Its limits, so you know them:

- **Commands run with your own rights.** There is no sandbox around them. In Automatic, a script that deletes files,
  or a command that uploads them, runs without asking.
- Data hidden in a web address's path or site name is not detected.
- An AI can be wrong or be misled by what it reads. Use **Ask first** for anything that matters, and keep backups.
- These protections are checked by the project's own tests only. Nobody independent has reviewed them, and there is
  **no warranty** (see the [licence](LICENSE)).

## Privacy

- Sent to Anthropic (or to the other provider you pick, which then receives the same things): your messages, attached files, a screenshot with each question you ask in the notch (if Screen Recording is allowed), the contents of
  files and command results Bloub reads in Code, what he sees in the browser, past chats he looks up, and the memory
  notes that go with a question. Web search runs there too.
- Websites opened in the browser receive the usual requests; the address bar searches with DuckDuckGo. Installing a
  skill reads it from GitHub.
- Speech is recognised on your Mac when macOS supports that, otherwise by Apple's service.
- Chats, sessions, memory and settings stay on your Mac, **unencrypted**. The key is in the Keychain.
- No analytics, no account.

## Build it in Xcode

```bash
git clone https://github.com/nubidubi09/Bloub.git
cd Bloub
open Assistant.xcodeproj
```

The project is signed with the author's own certificate, so first select the **Assistant** target →
**Signing & Capabilities** → set the signing certificate to **Sign to Run Locally**. Then press **Run**.

Run the tests (they never call the real Claude API):

```bash
xcodebuild test -project Assistant.xcodeproj -scheme Assistant -only-testing:AssistantTests CODE_SIGN_IDENTITY=-
```

## Where things are

| Path | What |
| --- | --- |
| `Assistant/` | The app (SwiftUI and AppKit) |
| `Assistant/Claude.swift`, `CodeAgent.swift` | Talking to Claude, and Code mode's tool loop |
| `Assistant/Bloub.swift` | The cloud and how he moves |
| `AssistantTests/` | Tests |
| `design/` | The icon set |
| `packaging/bloub.rb` | The Homebrew recipe |

## Working on it

Bloub is built by Ben together with Claude Code and GitHub Copilot, one small step at a time.

## Licence

[MIT](LICENSE). The terminal uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT).
