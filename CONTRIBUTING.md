# Contributing

Keep views in `Sources/TeamsLite` and state and services in `Sources/TeamsLiteCore`. Scope operations to the account, session and destination. Cedar and Harbor share IDs to catch cross-account leaks.

Run `swift test` and `swift run teams-lite --demo`. For UI changes, check `swift run teams-lite --snapshot /tmp/teams-lite.png`. Use fictional data only.

Describe the change and tests in your pull request. Preserve license notices and [MIT](LICENSE) compatibility.

[Agent guidelines](AGENTS.md) · [Report a vulnerability](SECURITY.md)
