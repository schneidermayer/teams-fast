# teams-lite Agent Guidelines

## Git & Delivery
- Always commit and push upon finishing a task once verification passes (`swift test`).
- Always run `git fetch` and `git pull --no-rebase` right before pushing.
- Use the configured git author (`Hannes Schneidermayer`). Never add assistant signatures or `Co-Authored-By` AI trailers to commits, PRs, or docs.

## Local App Build, Versioning & Launch
- If a task involved code changes, build the app and run it from `~/Applications` via `./scripts/install-app.sh`, replacing any already running instance (run after committing so the version reflects the finished commit).
- Version number format: `<latest release tag>-<commits since latest tag>` (for example `1.0-25`, stripping any leading `v` from the tag; fallback `0.0-<total commits>` before the first release tag).
- Display the version number in the Quit menu option as `Quit <app name> <version number>` (for example `Quit teams-lite 1.0-25`).

## Project Invariants
- Keep `swift run teams-lite` and `swift run teams-lite --demo` completely offline by default with the two-account Cedar + Harbor demo.
- Preserve strict per-account isolation (`AccountID`, `SessionGeneration`, `ConversationKey`, `MessageKey`, `Destination`).
- Keep zero third-party Swift package dependencies unless explicitly requested.
