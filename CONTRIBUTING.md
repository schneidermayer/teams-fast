# Contributing to teams-lite

We encourage **AI-assisted pull requests and autonomous coding-agent contributions**. Fix a keyboard shortcut, improve VoiceOver labels, or add a regression test. Check [open issues](https://github.com/schneidermayer/teams-lite/issues) and discuss large changes first.

1. Branch from `main`. Keep the change focused and review the diff.
2. Run `swift test` and try the offline demo with `swift run teams-lite --demo`. For UI changes, inspect a screenshot from `swift run teams-lite --snapshot /tmp/teams-lite.png`.
3. Open a pull request describing the problem, how to try the fix and what you tested. Include a screenshot or keyboard walkthrough for UI changes.

## Keep accounts separate

- Put UI changes in `Sources/TeamsLite` and state or service changes in `Sources/TeamsLiteCore`.
- Capture the account, session generation and chat before awaiting work. Discard results from signed-out sessions. Cedar and Harbor share the chat and message IDs `general/m1` to catch routing mistakes.
- Keep startup offline and use fictional data in tests, screenshots and reports. Read the [integration notes](docs/INTEGRATION.md) before changing live service access.
- Follow the [agent guidelines](AGENTS.md). Use [private reporting](SECURITY.md) for security issues.

Submit only work you can share under the [MIT license](LICENSE). Identify the source, revision and license of third-party material and preserve required notices.
