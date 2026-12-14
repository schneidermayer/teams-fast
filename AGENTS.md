# TeamZip Agent Guidelines

## Git & Delivery
- Always commit and push upon finishing a task once verification passes (`swift test`).
- Always run `git fetch` and `git pull --no-rebase` right before pushing.
- Use the configured git author (`Hannes Schneidermayer`). Never add assistant signatures or `Co-Authored-By` AI trailers to commits, PRs, or docs.

## Project Invariants
- Keep `swift run TeamZip` and `swift run TeamZip --demo` completely offline by default with the two-account Cedar + Harbor demo.
- Preserve strict per-account isolation (`AccountID`, `SessionGeneration`, `ConversationKey`, `MessageKey`, `Destination`).
- Keep zero third-party Swift package dependencies unless explicitly requested.
