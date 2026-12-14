# Rust + UniFFI Backend Evaluation

Evaluated on 14 December 2026 against the `ChatService` protocol boundary in [`Sources/TeamsLiteCore/ChatService.swift`](../Sources/TeamsLiteCore/ChatService.swift).

## Decision

**Keep `TeamsLiteCore` in zero-dependency Swift 6 for now.** A Rust library behind UniFFI does not currently earn its build and integration cost for a macOS-only native client. The `ChatService` protocol remains transport-agnostic so a Rust backend can still be dropped in behind it later without changing `AccountWorkspace` or the SwiftUI/AppKit UI.

## Boundary Check

teams-lite's backend boundary mirrors the clean separation seen in [Drift's backend boundary](https://github.com/domknez/drift/blob/eb807139b2aa8be8cb0923b674dd604f7c6285db/src/backend.rs) (no upstream code imported):

- `ChatService` exposes only typed async operations (`listConversations`, `fetchMessages`, `fetchThread`, `sendReply`, `toggleReaction`) and an `AsyncStream<ChatEvent>`.
- All multi-account invariants (opaque `AccountID`, `SessionGeneration`, `ConversationKey`, `MessageKey`, `Destination`, deduplication, draft preservation, cache isolation, and notification routing) live above the service boundary in `TeamsLiteCore`.
- Swapping `DemoChatService` or `GraphChatService` for a UniFFI-generated Swift wrapper requires zero changes to `AccountWorkspace`, `AppCoordinator`, or any view.

## Measured Swift 6 Baseline vs. Rust/UniFFI Trade-Offs

Measured on Apple M3 Max (macOS 27.2.1, Swift 6.4.2, release build, 2 accounts, 48 chats, 5,760 messages):

| Dimension | Current Swift 6 (`TeamsLiteCore`) | Rust + UniFFI alternative |
| --- | --- | --- |
| 2-account physical footprint | **53.4 MB** (target < 200 MB) | Similar (~50–60 MB; UI/AppKit dominates, not data model) |
| Warm switch p95 (100 runs) | **36.99 ms** (target < 50 ms) | Identical (bound by view layout, not core model) |
| Local search (5,760 messages) | **15.18 ms** | ~2–5 ms with Tantivy/SQLite FTS, unnecessary at current scale |
| Idle CPU (60s) | **0.04%** | Similar |
| Clean release build | ~11 s with `swift build -c release` | Requires Rust toolchain, Cargo, `uniffi-bindgen`, universal XCFramework packaging |
| Platform integration | Direct `URLSession`, `Security.framework` Keychain, `CryptoKit`, `Swift Concurrency` | Extra FFI serialization + bridging layer for TLS/Keychain/async streams |

## When to Revisit Rust

Adopt a Rust crate behind `ChatService` via UniFFI only if one or more of these become true:

1. **Cross-platform sharing:** teams-lite expands to Linux or Windows and needs a single shared sync/protocol/storage engine.
2. **Large offline archives (> 100k messages/account):** Full-text indexing (e.g., Tantivy or SQLite FTS5) and background incremental compaction outgrow simple in-memory/JSON per-account caches.
3. **Custom real-time transport:** A stateful persistent socket/sync engine with complex binary framing needs to be shared across clients.
