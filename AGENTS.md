# teams-lite

- Run `swift test`. After it passes, commit as Hannes Schneidermayer. Run `git fetch` and `git pull --no-rebase` immediately before pushing. Never add assistant signatures or co-author trailers.
- After committing code changes, run `./scripts/install-app.sh` to replace the running app and launch it from `~/Applications`.
- Use `<latest release tag without v>-<commits since tag>` or `0.0-<total commits>` before the first release. Show `Quit <app name> <version>`.
- Keep `swift run teams-lite` and `swift run teams-lite --demo` offline with Cedar and Harbor.
- Preserve account isolation through `AccountID`, `SessionGeneration`, `ConversationKey`, `MessageKey` and `Destination`.
- Add no third-party Swift packages unless explicitly requested.
