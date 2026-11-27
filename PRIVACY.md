# Bloub privacy policy

Last updated: 27 November 2026. It covers the Bloub app and the website `nubidubi09.github.io/Bloub`.

## The short version

- The Bloub project runs **no server**, has **no accounts, no analytics and no ads**, and receives none of your data.
- Your chats and settings stay on your Mac.
- To answer and to work, Bloub sends content from your Mac to the **AI provider you choose** (Anthropic by default),
  using your own key, and to the services you connect.

## What is stored on your Mac

- In `~/Library/Application Support/Assistant`, **unencrypted**: chats, Code sessions, memory, skills, your profile
  picture, what he did on his own, copies of files he changed (for Undo), a record of spending, and small log files
  about errors and learning.
- In your Mac's preferences: your settings.
- In the web storage macOS keeps for the app: sign-ins and data from websites opened in his browser.
- In your Mac's **Keychain**: your API keys, connector sign-ins and your Google app ID.

## What leaves your Mac

| When | What is sent | To whom |
| --- | --- | --- |
| You chat or use Code | Your messages, attached files, the contents of files and command results he reads, what he sees in his browser, past chats he looks up, and memory notes that fit the question | Your AI provider |
| You ask in the notch | The above, plus a picture of your screen with each question, if you allowed Screen Recording | Your AI provider |
| He works on his own (off until you switch it on) | What he reads for a job: calendar events (titles, times, places, notes, guests), chats, files, and, only if you switch them on, **messages and mail other people sent you** | Your AI provider |
| He searches the web | The search | Your AI provider; a search on his own only after you approve it |
| You use a connector | What a tool is given, and its reply (the reply also goes to your AI provider) | The service you connected |
| He or you use the browser | The usual web requests; the address bar searches with DuckDuckGo | The websites and DuckDuckGo |
| You install a skill from GitHub | A request for the files | GitHub |
| You talk to him | Your speech is recognised on your Mac when macOS supports that, otherwise by Apple | Apple, only in that case |
| You connect Google services | Sign-in data goes to Google. What he reads from Google is also sent to your AI provider to do what you asked | Google, your AI provider |

Messages and mail he sends, and calendar changes he proposes while working on his own, wait for your approval.

What these companies do with what they receive is described in their own policies, for example
[Anthropic's](https://www.anthropic.com/legal/privacy), [Apple's](https://www.apple.com/legal/privacy/),
[Google's](https://policies.google.com/privacy), [GitHub's](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement)
and [DuckDuckGo's](https://duckduckgo.com/privacy).

## Permissions macOS asks you for

Input Monitoring (the shortcut), Microphone and Speech Recognition (talking), Screen Recording (looking at your
screen), Calendar, Notifications, access to folders, and, if you switch them on, Full Disk Access (iMessage) and
control of the Mail and Messages apps. You can take each one back in System Settings.

## Other people's information

If you let Bloub read messages, mail, invitations or files from other people, their words are sent to your AI provider
too. You decide that, so make sure you are allowed to.

## Deleting your data

Delete single chats, memory notes and activity in the app. To remove everything:

1. In **Settings → Data**, choose to forget the browser's sign-ins and data. Then quit Bloub.
2. Delete `~/Library/Application Support/Assistant`.
3. Delete the Keychain items of `com.notchassistant.Assistant` (in Keychain Access).
4. In Terminal, run `defaults delete com.notchassistant.Assistant` and `brew uninstall bloub`.

Data already sent to a provider is handled under that provider's policy.

## The website

The website is hosted on GitHub Pages. GitHub records technical details of visits, such as your IP address, under its
own privacy statement. The site itself sets no cookies, uses no analytics and loads nothing from other companies.

## Changes and questions

Changes are visible in this file's history. Questions: [open an issue](https://github.com/nubidubi09/Bloub/issues).
Issues are public, so don't put personal information in them.
