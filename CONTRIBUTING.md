# Contributing

AI-assisted pull requests are welcome. Pick a focused change, review the generated diff and explain what you tested. Use fictional data in prompts and screenshots.

Views live in `Sources/TeamsLite`, state and services in `Sources/TeamsLiteCore`. Keep operations scoped to the account, session and destination. Cedar and Harbor share IDs to test isolation. Preserve [MIT](LICENSE) notices.

## Testing

Run `swift test` for offline unit and integration checks. Pull requests run these on macOS.

Run end-to-end and native UI tests only on request, for a release, or when they cover changed features. For feature changes, filter to the affected tests.

| Scope | Command |
| --- | --- |
| Reaction controls and visuals | `TEAMS_LITE_UI_TESTS=1 swift test --filter ReactionTests` |
| Window and notification reopening | `TEAMS_LITE_UI_TESTS=1 swift test --filter WindowTests` |
| All native UI tests | `TEAMS_LITE_UI_TESTS=1 swift test --filter TeamsLiteUITests` |
| Offline performance | `./scripts/check-performance.sh` |

Release tags (`v*`) run native UI and performance checks. Both are also available manually in Actions. Preview the reaction bar with `swift run teams-lite --snapshot /tmp/teams-lite.png`.

For the read-only Graph check, supply `TEAMS_LITE_TEST_GRAPH_TOKEN` (delegated `User.Read` and `Chat.Read`) and `TEAMS_LITE_TEST_USER_ID` through a private environment. Use a dedicated test account with a populated chat. Run `TEAMS_LITE_LIVE_GRAPH=1 swift test --filter GraphLiveContractTests`.
