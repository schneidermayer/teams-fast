# Contributing

Keep views in `Sources/TeamsLite` and services and state in `Sources/TeamsLiteCore`. Scope each operation to the account, session and destination. Cedar and Harbor deliberately share IDs to test isolation.

Run `swift test` and try `swift run teams-lite --demo`. For UI changes, check `swift run teams-lite --snapshot /tmp/teams-lite.png`. Use only fictional data. To measure performance, run `swift run -c release teams-lite --benchmark --idle-seconds 60`.

Describe the fix and tests in your pull request. Preserve required notices and submit work compatible with the [MIT license](LICENSE). See [agent guidelines](AGENTS.md) and [private security reporting](SECURITY.md).
