# Contributing

AI-assisted pull requests are welcome. Pick a focused change, review the generated diff and explain what you tested. Use fictional data in prompts and screenshots.

Views live in `Sources/TeamsLite`, state and services in `Sources/TeamsLiteCore`. Keep operations scoped to the account, session and destination. Cedar and Harbor share IDs to test isolation.

Run `swift test` and `swift run teams-lite --demo`. For UI changes, check `swift run teams-lite --snapshot /tmp/teams-lite.png`. Preserve [MIT](LICENSE) notices.
