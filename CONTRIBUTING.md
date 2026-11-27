# Contributing

Thank you for looking. Bloub is early, so small, clear changes are the most useful.

1. [Open an issue](https://github.com/nubidubi09/Bloub/issues) first and say what you want to change.
2. Build it as described in the [README](README.md#build-it-in-xcode).
3. Run the tests. **Tests must never call the real Claude API**; use the existing stand-ins.

   ```bash
   xcodebuild test -project Assistant.xcodeproj -scheme Assistant -only-testing:AssistantTests CODE_SIGN_IDENTITY=-
   ```

4. Send one pull request per change, and say what you tried and what you did not.

Don't commit keys, personal data or other people's content. Contributions are released under the [MIT licence](LICENSE).
Be kind. Security problems go through [SECURITY.md](SECURITY.md), not public issues.
